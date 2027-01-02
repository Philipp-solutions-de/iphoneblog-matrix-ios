//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The one file of Vendor/ElementX that the app target compiles: it implements the app's
// ChatScreenProviding (App/Sources/Bridge/ChatScreens.swift) with ChatKit's screens. Swapping the
// conversation views for another kit means replacing this file and the ChatKit framework.

import IBChatKit
import Combine
import MatrixRustSDK
import SwiftUI

@MainActor
final class ElementXChatScreens: ChatScreenProviding {
    private var session: ChatKitSession?
    private var sessionUserID: String?
    private var hosts: [ObjectIdentifier: HostAdapter] = [:]

    init() {
        ChatKitTheme.apply(.app)
        // The app's one layout rule (LayoutMode, ios#389), so ChatKit's iPad looks follow it.
        ChatKitLayout.isWide = { LayoutMode.of(idiom: LayoutMode.idiom, sizeClass: $0).isWide }
        // "Keine Verbindung" above the input field of a room or a thread (ios#610).
        ChatComposerNotice.shared.view = { AnyView(ConnectionBanner(aboveInput: true) { ConnectionStatus.shared.retryNow() }) }
        ChatOpenTrace.onFirstMessages = { Task { @MainActor in StartTrace.firstMessages() } }
        // "Link kopieren": the app's readable link (ChatLink), not matrix.to.
        ChatKitLinks.message = { roomID, alias, eventID in ChatLink.url(roomID: roomID, alias: alias, eventID: eventID) }
        ChatKitLinks.opensNothing = { LinkOpener.route($0, browser: .stored()) == .nothing }
        ChatKitLinks.videoStarts = {
            EpisodePlayer.pauseAll()
            BlogMedia.pauseEveryPage()
        }
        EpisodePlayer.pauseChatVideos = { ChatKitLinks.pauseVideos() }
        ChatKitLinks.videoFullScreen = { isFull, isTall in
            if isFull {
                OrientationGate.beginFullScreen(videoSize: isTall ? CGSize(width: 9, height: 16) : CGSize(width: 16, height: 9))
            } else {
                OrientationGate.endFullScreen()
            }
        }
        ChatKitLinks.isHere = { ChatLink.parse($0) != nil }
        ChatKitLinks.openOutside = { url in
            guard ChatLink.userID(url) == nil, ChatLink.parse(url) == nil else { return false }
            LinkOpener.open(url)
            return true
        }
    }

    func start(host: ChatHost) async throws {
        guard sessionUserID != host.userID || session == nil else { return }
        ChatPostingNotice.shared.privacyURL = URL(string: Brand.oauthPolicyURI)
        let newSession = try ChatKitSession(client: host.client, roomListService: host.roomListService)
        session = newSession
        sessionUserID = host.userID
        hosts = [:]
        // The one channel (ios#401): every question ChatKit asks outside a screen goes to this
        // account's host, and reset() drops it with all of them.
        ChatKitAccount.start(host: adapter(for: host))
        // The one receipt lookup (ios#412); a receipt from "Gelesen" that did not reach the server
        // says so (ios#379).
        ChatKitReadState.current = ReadState.shared
        ReadState.shared.failureNotice = { [weak host] text in host?.showMessage(text) }
    }

    func reset() {
        session = nil
        sessionUserID = nil
        hosts = [:]
        // The last account's answers, all at once: contacts, reads, GIFs, text only, mentions,
        // thread names, marks and notifications.
        ChatKitAccount.end()
        ChatPostingNotice.shared.reset()
        ChatKitBots.ids = []
        ChatImported.reset()
        // The last account's read state, on disk and in memory (ios#378, ios#412).
        ReadState.shared.forgetAll()
        ReadSender.forgetAll()
        ChatNewsLoader.forgetJoins()
        ChatNewsStore.shared.forget()
        ChatThreadSeen.forgetAll()
        // Signed out: no flag of the last account stays, and nothing writes for it.
        ChatThreadMarks.shared.marked = []
        ChatSteps.shared.reset()
        // Deleted accounts and erased thread replies (Konto löschen) of the last account.
        ChatKitDeletedAccounts.ids = []
        ChatKitBlocked.shared.forget()
        ChatKitOwnProfile.set(userID: nil, displayName: nil)
        ChatErasedReplies.shared.reset()
        ChatThreadRenames.shared.reset()
        ChatConversations.shared.reset()
    }

    func roomScreen(roomID: String, host: ChatHost) -> AnyView {
        guard let session else { return AnyView(ProgressView()) }
        return session.roomView(roomID: roomID, host: adapter(for: host))
    }

    func threadScreen(roomID: String, rootEventID: String, host: ChatHost) -> AnyView {
        guard let session else { return AnyView(ProgressView()) }
        return session.threadView(roomID: roomID, rootEventID: rootEventID, host: adapter(for: host))
    }

    func roomScreenUnderBar(roomID: String, host: ChatHost) -> AnyView {
        AnyView(roomScreen(roomID: roomID, host: host).environment(\.chatRoomHeaderHidden, true))
    }

    func roomScreenUnderFloatingBar(roomID: String, host: ChatHost, barHeight: CGFloat) -> AnyView {
        AnyView(roomScreenUnderBar(roomID: roomID, host: host).environment(\.chatTimelineTopInset, barHeight))
    }

    func roomScreenUnderFloatingBar(roomID: String, host: ChatHost, barHeight: CGFloat,
                                    onReady: @escaping () -> Void) -> AnyView {
        AnyView(roomScreenUnderFloatingBar(roomID: roomID, host: host, barHeight: barHeight)
            .environment(\.chatScreenReady, onReady))
    }

    func discussionScreen(roomID: String, rootEventID: String, host: ChatHost, startPostInHeader: Bool) -> AnyView {
        let screen = threadScreen(roomID: roomID, rootEventID: rootEventID, host: host)
            .environment(\.chatThreadHeaderHidden, true)
        guard startPostInHeader else { return AnyView(screen) }
        // The header above shows the article: its start post is not repeated below it (the
        // rows watch ChatHeaderRoots and leave it out once the screen is on).
        return AnyView(screen
            // No replies yet: one calm note right under the header, not the start post's date
            // and count at the bottom above the composer (#320).
            .overlay(alignment: .top) { EmptyDiscussionNote(rootEventID: rootEventID) }
            .onAppear { ChatHeaderRoots.shared.show(rootEventID) }
            .onDisappear { ChatHeaderRoots.shared.hide(rootEventID) })
    }

    func discussionScreen(roomID: String, rootEventID: String, host: ChatHost, startPostInHeader: Bool,
                          onWriting: @escaping @MainActor (Bool) -> Void) -> AnyView {
        AnyView(discussionScreen(roomID: roomID, rootEventID: rootEventID, host: host, startPostInHeader: startPostInHeader)
            .environment(\.chatWriting, onWriting))
    }

    func focus(roomID: String, eventID: String, isNews: Bool) {
        session?.focus(roomID: roomID, eventID: eventID, isNews: isNews)
    }

    func focus(roomID: String, threadRootEventID: String, eventID: String, isNews: Bool) {
        session?.focus(roomID: roomID, eventID: eventID, threadRootEventID: threadRootEventID, isNews: isNews)
    }

    func threadsEntry(host: ChatHost, open: @escaping () -> Void) -> AnyView {
        guard let session else { return AnyView(EmptyView()) }
        return session.threadsEntryView(open: open)
    }

    func involvedThreads() -> AnyPublisher<[InvolvedThread], Never> {
        guard let session else { return Just([]).eraseToAnyPublisher() }
        return session.involvedThreads()
            .map { threads in
                threads.map {
                    InvolvedThread(roomID: $0.roomID, roomName: $0.roomName, rootEventID: $0.rootEventID,
                                   rootText: $0.rootText, rootSenderID: $0.rootSenderID, rootSenderName: $0.rootSenderName,
                                   replies: $0.replies, latestSenderID: $0.latestSenderID,
                                   latestSenderName: $0.latestSenderName, latestText: $0.latestText,
                                   lastActivity: $0.lastActivity, isUnread: $0.isUnread)
                }
            }
            .eraseToAnyPublisher()
    }

    func setBots(_ ids: Set<String>) { ChatKitBots.ids = ids }
    func setDeletedAccounts(_ ids: Set<String>) { ChatKitDeletedAccounts.ids = ids }
    func setBlockedAccounts(_ ids: Set<String>) { ChatKitBlocked.shared.set(ids) }
    func setOwnProfile(userID: String, displayName: String?) { ChatKitOwnProfile.set(userID: userID, displayName: displayName) }
    func setThreadNames(_ names: [String: String]) { ChatKitThreadNames.shared.names = names }
    func setThreadRenames(_ lines: [String: [ThreadNames.Line]]) {
        ChatThreadRenames.shared.set(lines.mapValues { $0.map { ChatThreadRename(eventID: $0.eventID, date: $0.date, text: $0.text) } })
    }
    func setConversations(_ rooms: [String: ConversationInfo]) {
        ChatConversations.shared.set(rooms.mapValues {
            .init(name: $0.name, isWritable: $0.isWritable, theirYes: DirectMessagesTexts.notice(acceptedBy: $0.name, by: $0.name),
                  myYes: DirectMessagesTexts.notice(acceptedBy: nil, by: $0.name), yesID: $0.yesID)
        })
    }
    func setPinnableRooms(_ roomIDs: Set<String>) {
        if ChatThreadPins.shared.pinnableRooms != roomIDs { ChatThreadPins.shared.pinnableRooms = roomIDs }
    }
    func setThreadMarks(_ marked: Set<String>) {
        if ChatThreadMarks.shared.marked != marked { ChatThreadMarks.shared.marked = marked }
    }

    func refreshThreadReads() {
        session?.refreshThreadReads()
    }

    func markThreadsSeen(_ threads: [InvolvedThread]) {
        session?.markThreadsSeen(threads.map { (roomID: $0.roomID, rootEventID: $0.rootEventID) })
    }

    func threadsScreen(host: ChatHost) -> AnyView {
        guard let session else { return AnyView(ProgressView()) }
        return session.threadsView(host: adapter(for: host))
    }

    /// ChatKit holds its host weakly; the adapter lives here for as long as the account does.
    private func adapter(for host: ChatHost) -> HostAdapter {
        let key = ObjectIdentifier(host)
        if let adapter = hosts[key] { return adapter }
        let adapter = HostAdapter(host)
        hosts[key] = adapter
        return adapter
    }
}

/// Hands everything ChatKit asks to the app's ChatHost: a screen's navigation and the account's
/// answers. Without a host (the account is gone) each answer is ChatKit's own default.
@MainActor
final class HostAdapter: ChatKitHost {
    private weak var host: ChatHost?

    init(_ host: ChatHost) { self.host = host }

    func openThread(roomID: String, rootEventID: String) { host?.openThread(roomID: roomID, rootEventID: rootEventID) }
    func openRoom(roomID: String) { host?.openRoom(roomID: roomID) }
    func openUser(userID: String) { host?.openUser(userID: userID) }
    func openURL(_ url: URL) { host?.openURL(url) }
    func showMessage(_ text: String) { host?.showMessage(text) }
    func reportMessage(roomID: String, eventID: String) { host?.reportMessage(roomID: roomID, eventID: eventID) }
    func pickGIF(roomID: String, send: @escaping @MainActor (ChatGIF) -> Void) {
        host?.pickGIF(roomID: roomID) { mxc, width, height, size in
            send(ChatGIF(mxc: mxc, width: width, height: height, size: size))
        }
    }

    func shareContact(userID: String) { host?.shareContact(userID: userID) }
    func messageOffer(to userID: String) async -> ChatMessageOffer? { await host?.messageOffer(to: userID) }
    func didSee(roomID: String, threadRootEventID: String?, eventID: String, isPrivate: Bool) {
        host?.didSee(roomID: roomID, threadRootEventID: threadRootEventID, eventID: eventID, isPrivate: isPrivate)
    }
    func didOpenRoom(roomID: String, isMarkedUnread: Bool) { host?.didOpenRoom(roomID: roomID, isMarkedUnread: isMarkedUnread) }
    func typing(roomID: String) async -> [String]? { await host?.typing(roomID: roomID) }
    func markRead(_ reading: ChatNews.Reading, roomID: String, newest: (eventID: String, date: Date)?) {
        host?.markRead(reading, roomID: roomID, newest: newest)
    }
    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool {
        host?.isOnScreen(roomID: roomID, threadRootEventID: threadRootEventID) ?? false
    }
    func offersGIFs(roomID: String) -> Bool { host?.offersGIFs(roomID: roomID) ?? false }
    func gifNeedsTags(sha256: String) async -> Bool { await host?.gifNeedsTags(sha256: sha256) ?? false }
    func tagGIF(sha256: String, tags: [String]) async { await host?.tagGIF(sha256: sha256, tags: tags) }
    func parseGIFTags(_ text: String) -> (tags: [String], problem: String?) { host?.parseGIFTags(text) ?? ([], nil) }
    func isTextOnly(roomID: String) -> Bool { host?.isTextOnly(roomID: roomID) ?? false }
    func isDiscussionRoom(roomID: String) -> Bool { host?.isDiscussionRoom(roomID: roomID) ?? false }
    func discussionParticipants(roomID: String, rootEventID: String) async -> Set<String> {
        await host?.discussionParticipants(roomID: roomID, rootEventID: rootEventID) ?? []
    }
    func loadThreadName(roomID: String, rootEventID: String) { host?.loadThreadName(roomID: roomID, rootEventID: rootEventID) }
    func mayRenameThread(roomID: String, rootEventID: String) async -> Bool {
        await host?.mayRenameThread(roomID: roomID, rootEventID: rootEventID) ?? false
    }
    func renameThread(roomID: String, rootEventID: String, to name: String) async throws {
        try await host?.renameThread(roomID: roomID, rootEventID: rootEventID, to: name)
    }
    func markThread(roomID: String, rootEventID: String, marked: Bool) {
        host?.markThread(roomID: roomID, rootEventID: rootEventID, marked: marked)
    }
    func refreshThreadMarks() { host?.refreshThreadMarks() }
    func erasedReplies(roomID: String, rootEventID: String) async -> [ChatErasedReply] {
        await host?.erasedReplies(roomID: roomID, rootEventID: rootEventID)
            .map { ChatErasedReply(eventID: $0.eventID, date: $0.date) } ?? []
    }
    func waitToAskAgain(_ pause: Duration) async { await host?.waitToAskAgain(pause) }
}

/// "Noch keine Antworten. Schreib die erste." under an article discussion's header while its
/// thread has no reply (ChatHeaderRoots.empty, #320).
private struct EmptyDiscussionNote: View {
    let rootEventID: String
    @ObservedObject private var roots = ChatHeaderRoots.shared

    var body: some View {
        if roots.empty.contains(rootEventID) {
            Text("Noch keine Kommentare. Schreib den ersten.")
                .font(Theme.Font.body)
                .foregroundStyle(Theme.ink3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.page)
                .padding(.vertical, Theme.Space.row)
                .allowsHitTesting(false)
                .accessibilityIdentifier("discussion.empty")
        }
    }
}
