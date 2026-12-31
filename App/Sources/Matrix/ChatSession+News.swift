//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **New and read, wired to this account** (ios#551): what the marks are told (ChatNewsStore), when
// the server is asked (ChatNewsLoader), how reading elsewhere is noticed (ReadElsewhereSource) and
// where reading goes out (ReadSender).

import Combine
import Foundation
import IBChatKit

@MainActor
final class SessionNews {
    private unowned let session: ChatSession
    private let store = ChatNewsStore.shared
    let sender: ReadSender
    private let loader: ChatNewsLoader
    private let invites: InviteReceipts
    private let elsewhere: ReadElsewhereSource
    private let hint: ReadHint
    private let told = PassthroughSubject<Void, Never>()
    private var watches = Set<AnyCancellable>()
    private var inFront = true, isStarted = false
    private var retry: Task<Void, Never>?
    private var pause = RetryPause()
    /// Back from an outage: the server's counts are asked for again once the waiting receipts are
    /// out. Their request gives up after some tries (askServerCounts, hub#205).
    private var asksCounts = false

    init(session: ChatSession) {
        self.session = session
        let store = store
        sender = ReadSender(userID: session.userID, store: store, state: .shared, send: { [weak session] roomID, receipt, isPrivate in
            guard let session else { throw CancellationError() }
            try await session.send(receipt, roomID: roomID, isPrivate: isPrivate)
        }, isRefused: ChatSession.isRefusal, clearRoomMark: { [weak session] roomID in
            try await session?.roomMarks.set(roomID, marked: false)
        }, clearThreadMark: { [weak session] roomID, root in
            await session?.threadMarks.set(roomID: roomID, root: root, marked: false)
        })
        loader = ChatNewsLoader(userID: session.userID, store: store, api: { [weak session] method, path, body in
            guard let session else { throw CancellationError() }
            return try await session.api(method, path, body: body)
        }, status: MatrixREST.status, defaults: .standard, threadFlags: { [weak session] in session?.threadMarks.take(roomID: $0, content: $1) })
        loader.isTapped = { [weak session] in session?.apiPause.letThrough(RequestPause.address($0, $1)) }
        invites = InviteReceipts(rooms: { Array(store.rooms.values) }, wasInvited: { [weak session] join in
            guard let session else { throw CancellationError() }
            do {
                let path = ChatNewsLoader.memberPath(room: join.roomID, event: join.eventID)
                let answer = try JSONSerialization.jsonObject(with: await session.api("GET", path)) as? [String: Any]
                return ChatNewsFeed.wasInvited(answer?["event"] as? [String: Any] ?? [:]) ?? false
            } catch let error where [400, 403, 404].contains(MatrixREST.status(of: error)) { return false }
        }, send: { [weak session] join, scope in
            guard let session else { throw CancellationError() }
            do {
                try await session.send(.init(scope, eventID: join.eventID, time: join.date), roomID: join.roomID, isPrivate: true)
            } catch where ChatSession.isRefusal(error) {} // and will be the next time
        }, changed: { [weak session] in session?.countsAsk.moved() })
        let told = told
        let path = "/_matrix/client/v3/user/\(MatrixREST.segment(session.userID))/account_data/\(ReadHint.eventType)"
        hint = ReadHint(stored: { [weak session] in
            guard let json = try? await session?.client.accountData(eventType: ReadHint.eventType) else { return nil }
            return ReadHint.ts(try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        }, write: { [weak session] ts in
            guard let session else { throw CancellationError() }
            _ = try await session.api("PUT", path, body: JSONSerialization.data(withJSONObject: ["ts": ts]))
        }, changed: { told.send() })
        elsewhere = StoreLook(places: { store.placesWithNews }, look: { await ReadState.shared.refresh(roomID: $0.roomID, root: $0.root) })
    }

    /// A mark set or cleared here tells the other devices; one of theirs asks the server (C43).
    private func watchMarks() {
        session.threadMarks.hint = hint
        sender.during = { [hint] in await hint.action($0) }
        loader.hintAnswered = { [hint] in if let ts = ReadHint.ts($0) { hint.answered(ts) } }
        loader.blockedAnswered = { [weak session] in session?.blocked.heard($0) }
        told.sink { [weak self] in self?.update() }.store(in: &watches)
        sender.leftWaiting = { [weak self] in self?.tryAgainLater() }
        // Until the next change of the room list nothing else would ask, and a thread that does not
        // know its first new reply reads nothing (ios#626).
        loader.leftOpen = { [weak self] in self?.tryAgainLater() }
    }

    /// This device's own state goes on top of the server's, and every change of it shows at once.
    func attach() {
        store.around = .init(
            readUpTo: { ReadState.shared.readUpTo(roomID: $0, scope: $1) },
            steps: { ChatSteps.shared.settings },
            serverCount: { [weak session] in session?.serverCounts?.unread(.init(roomID: $0, root: $1)) },
            isMuted: { [weak session] in session?.notificationPrefs.roomModes[$0] == .mute },
            isRoomMarked: { [weak session] id in session?.rooms.rooms.first { $0.id == id }?.isMarkedUnread == true },
            markedThreads: { [weak session] id in
                Set((session?.threadMarks.marked ?? []).filter { $0.hasPrefix(id + "|") }.map { String($0.dropFirst(id.count + 1)) })
            },
            isHidden: { ChatThreadHidden.shared.isHidden(roomID: $0, rootEventID: $1) },
            blocked: { ChatKitBlocked.shared.isKnown ? ChatKitBlocked.shared.ids : nil })
        store.wants = { [weak loader] place in Task { await loader?.want(place) } }
        store.asksAgain = { [weak loader] in await loader?.askAgain($0) }
        guard watches.isEmpty else { return }
        watchMarks()
        // @Published tells before the new value is in place; the next turn has it.
        Publishers.MergeMany(ReadState.shared.$revision.map { _ in () }.eraseToAnyPublisher(),
                             session.threadMarks.$marked.map { _ in () }.eraseToAnyPublisher(),
                             session.notificationPrefs.$roomModes.map { _ in () }.eraseToAnyPublisher(),
                             ChatThreadHidden.shared.objectWillChange.map { _ in () }.eraseToAnyPublisher(),
                             ChatSteps.shared.$settings.map { _ in () }.eraseToAnyPublisher(),
                             session.rooms.$rooms.map { $0.filter(\.isMarkedUnread).map(\.id) }.removeDuplicates().map { _ in () }.eraseToAnyPublisher())
            .receive(on: DispatchQueue.main)
            .sink { [store] in store.refresh() }
            .store(in: &watches)
        store.$rooms.map { _ in () }.receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.elsewhere.dotsChanged()
                self?.showThreadsMark()
                if let self { self.session.countsAsk.arrived(self.store.followedNews) }
                Task { [weak self] in await self?.sender.marksChanged() }
            }
            .store(in: &watches)
        session.forYou.objectWillChange.receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.showThreadsMark() }
            .store(in: &watches)
        session.rooms.updates
            .throttle(for: .seconds(1), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] in self?.update() }
            .store(in: &watches)
        // iOS has its network back, or the sync works again after an error: the server alone can be
        // away while iOS sees nothing of it (ios#563).
        ConnectionStatus.shared.$cameBack.dropFirst().map { _ in () }
            .merge(with: ConnectionStatus.shared.$syncStruggling.removeDuplicates().dropFirst().filter { !$0 }.map { _ in () })
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in
                self?.store.isBehind = true
                self?.pause.reset()
                self?.asksCounts = true
                self?.update()
            }
            .store(in: &watches)
    }

    /// A room (`root` nil) or a thread comes off Stumm: what came meanwhile is read, before the step
    /// shows (C61). Where older posts do not come in time, nothing is.
    func leaveStumm(_ roomID: String, root: String?) async {
        // The counting holds only #one's rooms.
        if session.directMessages.isConversation(roomID) { return await session.readConversation(roomID) }
        await store.completeForLeavingStumm(roomID: roomID, root: root)
        await sender.offStumm(roomID: roomID, root: root)
    }

    /// "Threads" lists every room's threads but direct messages'. Until the server has answered:
    /// the threads you take part in, as "Für dich" knows them.
    private func showThreadsMark() {
        guard let rooms = session.threadsRoomIDs else { return }
        let mark = store.threadsMark(in: rooms) ?? (session.forYou.threads.contains(where: session.forYou.isUnread) ? .dot : .none)
        if session.router.threadsMark != mark { session.router.threadsMark = mark }
    }

    /// The first screen is there.
    func start() {
        isStarted = true
        elsewhere.setInFront(inFront)
        hint.setInFront(inFront)
        update()
    }

    func setInFront(_ inFront: Bool) {
        self.inFront = inFront
        if !inFront {
            retry?.cancel()
            retry = nil
            store.isBehind = true
        }
        guard isStarted else { return }
        elsewhere.setInFront(inFront)
        hint.setInFront(inFront)
        update()
    }

    func stop() {
        isStarted = false
        watches = []
        sender.forgetStarts()
        retry?.cancel()
        loader.stop()
        invites.stop()
        elsewhere.setInFront(false)
        hint.setInFront(false)
    }

    /// Asks again while an answer is missing or a reading waits to go out. Nothing of it shows; the
    /// marks stay with what is known.
    private func update() {
        guard isStarted, inFront else { return }
        retry?.cancel()
        retry = nil
        Task {
            let isStuck = await sender.sendWaiting()
            if asksCounts, !isStuck {
                asksCounts = false
                session.countsAsk.moved()
            }
            let asked = store.timesBehind
            if await loader.refresh() {
                guard store.caughtUp(asked: asked) else { return update() } // away meanwhile
                store.answered(everything: !loader.isIncomplete)
            }
            guard loader.isIncomplete || isStuck else {
                pause.reset()
                // Last: the marks' own requests are through, those of the first screen before them.
                if isStarted { await invites.look() }
                return
            }
            retry?.cancel()
            retry = nil
            tryAgainLater()
        }
    }

    /// After 5 s, then ever later up to 5 minutes. One that is already on its way stays.
    private func tryAgainLater() {
        guard isStarted, inFront, retry == nil else { return }
        retry = Task { [weak self, pause] in
            try? await Task.sleep(for: pause.length)
            guard !Task.isCancelled, let self else { return }
            self.pause.isOver()
            update()
        }
    }
}

/// How long to wait before the next try by itself: 5 s, then twice as long each time, at most 5
/// minutes. Only a pause that ran to its end makes the next one longer: while the server is away,
/// several requests fail within a second or two, and each of them counted (ios#626).
struct RetryPause {
    private var tries = 0

    var length: Duration { .seconds(min(300, 5 * pow(2, Double(tries)))) }
    mutating func isOver() { tries = min(tries + 1, 10) }
    mutating func reset() { tries = 0 }
}

extension ChatSession {
    /// The rooms whose threads count for the mark on "Threads": all but those of two. The Blog room is
    /// one of them, a comment under an article marks "Threads" (C49). Nil until the Blog room is known:
    /// a reply under an article is no thread of a room (ios#578).
    var threadsRoomIDs: Set<String>? {
        guard !isBlogUnknown else { return nil }
        return Set(rooms.rooms.filter { !$0.isDirect }.map(\.id)).subtracting(directMessages.conversationIDs)
    }
}
