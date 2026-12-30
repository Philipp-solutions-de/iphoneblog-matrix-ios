//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Direct messages, wired to this account (hub#234).

#if DIRECT_MESSAGES
import Combine
import Foundation
import IBChatKit
import MatrixRustSDK

extension ChatSession {
    func attachDirectMessages() {
        directMessages.attach(.init(
            server: DirectMessagesServer(userID: userID) { [weak self] method, path, body in
                guard let self else { throw CancellationError() }
                return try await call(method, path, body: body)
            },
            isMember: { [weak self] in
                guard let self, router.membershipKnown else { return nil }
                return router.isMember
            },
            otherRooms: { [weak self] in
                guard let self, router.membershipKnown else { return [] }
                return Set(rooms.rooms.map(\.id)).subtracting(sharedRooms)
            },
            revision: { [weak self] in
                guard let self else { return 0 }
                return await Self.roomsRevision(client, without: sharedRooms)
            },
            marks: { [weak self] in
                guard let json = try? await self?.client.accountData(eventType: DirectMessagesMarks.type) else { return .init() }
                return .init(content: try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
            },
            name: { [weak self] person in
                guard let self else { return "" }
                return await mentions.name(of: person, session: self)
            },
            openRequests: { open in Task { await RequestPushes.sweep(open: open, shelf: DeliveredPushes()) } }))
        // Blocked in another client too: the marks of that person's messages go (C127).
        ignoredHandle = client.subscribeToIgnoredUsers(listener: IgnoredListener { [weak self] users in
            Task { @MainActor in self?.mentions.setBlocked(Set(users)) }
        })
        router.isConversation = { [weak self] in self?.directMessages.isConversation($0) == true }
        // @Published tells before the new value is in place; the next turn has it.
        directMessagesWatch = directMessages.objectWillChange.map { _ in () }
            .merge(with: rooms.$rooms.map { _ in () }, forYou.objectWillChange.map { _ in () }, mentions.$blocked.map { _ in () })
            .receive(on: RunLoop.main)
            .sink { [weak self] in self?.showDirectMessages() }
        showDirectMessages()
    }

    private var sharedRooms: Set<String> { rooms.channelIDs.union(oneRooms.map(\.id)).union([blogRoomID].compactMap { $0 }) }

    /// Moves when an invitation comes or goes, a room is joined or left, or someone joins or leaves
    /// one. The SDK's store has all of it, so this asks no server.
    private nonisolated static func roomsRevision(_ client: Client, without shared: Set<String>) async -> Int {
        var hasher = Hasher()
        for line in client.rooms().filter({ !shared.contains($0.id()) })
            .map({ "\($0.id()) \($0.membership()) \($0.joinedMembersCount()) \($0.invitedMembersCount())" }).sorted() {
            hasher.combine(line)
        }
        return hasher.finalize()
    }

    /// What the chat views and the tab show of them.
    private func showDirectMessages() {
        directMessages.setBlocked(mentions.blocked)
        let infos = partners.reduce(into: [String: ConversationInfo]()) { infos, partner in
            infos[partner.key] = .init(name: partner.value.name, isWritable: directMessages.conversation(partner.key)?.writable ?? true,
                                             yesID: directMessages.yes[partner.key])
        }
        for screens in ChatScreens.all { screens.setConversations(infos) }
        if router.hasDirects != directMessages.isOn { router.hasDirects = directMessages.isOn }
        let mark = directMark
        if router.directMark != mark { router.directMark = mark }
        let dot = DirectMessagesChoices.requestShowsDotOnOneTab && directMessages.hasNewRequest
        if router.oneDot != dot { router.oneDot = dot }
    }

    /// The tile "Direkt": the unread messages of all conversations, which "Für dich" and the icon
    /// count already; without one a dot for a new request or a conversation marked by hand.
    private var directMark: ChatNews.Mark {
        // Someone blocked is in no number and has no dot, whichever client blocked them.
        let conversations = Set(partners.keys).subtracting(directMessages.conversations(with: mentions.blocked))
        let unread = conversations.reduce(0) { $0 + forYou.unread(inConversation: $1) }
        if unread > 0 { return .mentions(unread, others: true) }
        return directMessages.hasNewRequest || conversations.contains(where: forYou.markedRooms.contains) ? .dot : .none
    }

    // MARK: Starting one

    /// Someone else with an account of their own here: no bot, nobody deleted or imported from Slack.
    func isPersonToWriteTo(_ userID: String) -> Bool {
        ContactShare.canShare(with: userID, me: self.userID) && !ImportedAuthor.isImported(userID)
            && !SharedStorage.bots.contains(userID) && !DeletedAccounts.isDeleted(userID)
    }

    /// In the sheet of a member (hub#241), for those who moderate the room. Who cannot be written to
    /// gets no row; the profile says why.
    func messageOffer(to userID: String) async -> ChatMessageOffer? {
        guard isPersonToWriteTo(userID), let offer = await directMessages.offerNow(for: userID) else { return nil }
        return ChatMessageOffer(title: offer.title) { [weak self] in
            guard let self else { return }
            if let route = directMessages.route(to: offer) { return router.openDirect(route) }
            router.profile = Router.Person(userID: userID, shareNow: false, asksNow: true)
        }
    }

    // MARK: Declining and blocking

    /// The other one learns nothing of any of the three. Blocked and reported by Matrix's own
    /// means, the report with the request's sentence, and then the request is hidden.
    func decline(_ request: DirectMessagesAnswer.Received, _ way: DeclineWay) async throws(DirectMessagesFailure) {
        let moderation = SessionModeration(session: self)
        do {
            switch way {
            case .only: break
            case .block: try await moderation.ignore(userID: request.from)
            case .report: try await moderation.reportUser(userID: request.from, reason: "Anfrage für ein Gespräch: „\(request.text)“")
            }
        } catch { throw .noAnswer }
        directMessages.decline(request)
    }

    /// Before a block: what is unread from this person is read. Afterwards the server refuses the
    /// receipt, and its count would keep them.
    func readConversations(with userID: String) -> [() async -> Void] {
        directMessages.conversations(with: [userID]).sorted().map { room in { [weak self] in await self?.readConversation(room) } }
    }

    /// The other one in each conversation this account is still in. Their name also after they left;
    /// before the server's list names a new conversation, the room's own name.
    var partners: [String: ForYouModel.Conversation.Person] {
        rooms.rooms.reduce(into: [:]) { partners, room in
            guard directMessages.isConversation(room.id) else { return }
            let person = directMessages.conversation(room.id)?.with
            partners[room.id] = .init(id: person ?? "", name: person.flatMap { directMessages.names[$0] } ?? room.name)
        }
    }

    /// The newest message of each conversation, neither muted nor with someone blocked, with the line
    /// it has under "Direkt". `known`: while a message is on its way the room names none.
    func talks(known: [String: ForYouModel.Talk]) -> [String: ForYouModel.Talk] {
        let steps = forYouSteps
        let summaries = Dictionary(rooms.rooms.map { ($0.id, $0) }) { first, _ in first }
        return partners.reduce(into: [:]) { talks, partner in
            let (room, person) = partner
            guard steps.shows(conversation: room) else { return }
            guard let summary = summaries[room], let time = summary.lastActivity else { return talks[room] = known[room] }
            talks[room] = .init(partner: person, line: DirectMessagesTexts.lastLine(summary.lastLine, isMine: summary.lastSenderID == userID),
                                date: Date(timeIntervalSince1970: Double(time) / 1000))
        }
    }

    /// All of a conversation as read: "Als gelesen markieren", and setting it to Stumm or back.
    func readConversation(_ roomID: String) async {
        guard let newest = await newestInConversation(roomID) else { return }
        await news.sender.read(.seen(newest.eventID, root: nil), roomID: roomID, date: newest.date)
        countsAsk.moved()
    }
}

private final class IgnoredListener: IgnoredUsersListener, @unchecked Sendable {
    let onChange: ([String]) -> Void
    init(_ onChange: @escaping ([String]) -> Void) { self.onChange = onChange }
    func call(ignoredUserIds: [String]) { onChange(ignoredUserIds) }
}
#endif
