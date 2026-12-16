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
        ChatOpenTrace.onFirstMessages = { Task { @MainActor in StartTrace.firstMessages() } }
        // "Link kopieren": the app's readable link (ChatLink), not matrix.to.
        ChatKitLinks.message = { roomID, alias, eventID in ChatLink.url(roomID: roomID, alias: alias, eventID: eventID) }
    }

    func start(host: ChatHost) async throws {
        guard sessionUserID != host.userID || session == nil else { return }
        ChatPostingNotice.shared.privacyURL = URL(string: Brand.oauthPolicyURI)
        let newSession = try ChatKitSession(client: host.client, roomListService: host.roomListService)
        session = newSession
        sessionUserID = host.userID
        // Beside start, not inside it: an await here let a second start() through the guard
        // above before sessionUserID was set, and two sessions broke sending (#88's CI).
        Task { await newSession.startPendingReplies() }
        hosts = [:]
        ChatKitContacts.share = { [weak host] userID in host?.shareContact(userID: userID) }
        ChatKitReads.isOnScreen = { [weak host] roomID, threadRoot in
            host?.isOnScreen(roomID: roomID, threadRootEventID: threadRoot) ?? false
        }
        ChatKitReads.seen = { [weak host] roomID, threadRoot, eventID, isPrivate in
            host?.didSee(roomID: roomID, threadRootEventID: threadRoot, eventID: eventID, isPrivate: isPrivate)
        }
        // The one receipt lookup (ios#412); a receipt from "Gelesen" that did not reach the server
        // says so (ios#379).
        ChatKitReadState.current = ReadState.shared
        ReadState.shared.failureNotice = { [weak host] text in host?.showMessage(text) }
        ChatGIFLibrary.isOffered = { [weak host] roomID in host?.offersGIFs(roomID: roomID) ?? false }
        ChatTextOnly.isTextOnly = { [weak host] roomID in host?.isTextOnly(roomID: roomID) ?? false }
        ChatTextOnly.showHint = { [weak host] in host?.showMessage(ChatTextOnly.hint) }
        ChatMentionScope.isDiscussionRoom = { [weak host] roomID in host?.isDiscussionRoom(roomID: roomID) ?? false }
        ChatMentionScope.participants = { [weak host] roomID, rootEventID in
            await host?.discussionParticipants(roomID: roomID, rootEventID: rootEventID) ?? []
        }
        ChatGIFLibrary.needsTags = { [weak host] sha256 in await host?.gifNeedsTags(sha256: sha256) ?? false }
        ChatGIFLibrary.addTags = { [weak host] sha256, tags in await host?.tagGIF(sha256: sha256, tags: tags) }
        ChatGIFLibrary.parseTags = { [weak host] text in host?.parseGIFTags(text) ?? ([], nil) }
    }

    func reset() {
        session = nil
        sessionUserID = nil
        hosts = [:]
        ChatPostingNotice.shared.reset()
        ChatKitContacts.share = nil
        ChatKitReads.isOnScreen = nil
        ChatKitReads.seen = nil
        ChatKitBots.ids = []
        ChatImported.reset()
        // The last account's read state, on disk and in memory (ios#378, ios#412).
        ReadState.shared.forgetAll()
        ChatThreadSeen.forgetAll()
        // Signed out: no flag of the last account stays, and nothing writes for it.
        ChatThreadMarks.shared.marked = []
        ChatThreadMarks.shared.set = nil
        ChatThreadMarks.shared.refresh = nil
        ChatThreadFollows.shared.followed = []
        ChatThreadFollows.shared.set = nil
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

    func focus(roomID: String, eventID: String) {
        session?.focus(roomID: roomID, eventID: eventID)
    }

    func focus(roomID: String, threadRootEventID: String, eventID: String) {
        session?.focus(roomID: roomID, eventID: eventID, threadRootEventID: threadRootEventID)
    }

    func firstNewReply(roomID: String, rootEventID: String) async -> String? {
        await session?.firstNewReply(roomID: roomID, rootEventID: rootEventID)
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
    func setThreadNames(_ names: [String: String]) { ChatKitThreadNames.shared.names = names }
    func setPinnableRooms(_ roomIDs: Set<String>) {
        if ChatThreadPins.shared.pinnableRooms != roomIDs { ChatThreadPins.shared.pinnableRooms = roomIDs }
    }
    func setThreadNameLoader(_ load: @escaping (_ roomID: String, _ rootEventID: String) -> Void) {
        ChatKitThreadNames.shared.load = load
    }
    func setThreadMarks(_ marked: Set<String>) {
        if ChatThreadMarks.shared.marked != marked { ChatThreadMarks.shared.marked = marked }
    }
    func setThreadMarker(set: @escaping (_ roomID: String, _ rootEventID: String, _ marked: Bool) -> Void,
                         refresh: @escaping () -> Void) {
        ChatThreadMarks.shared.set = set
        ChatThreadMarks.shared.refresh = refresh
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

/// Hands ChatKit's navigation requests to the app's ChatHost.
@MainActor
private final class HostAdapter: ChatKitHost {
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
}

/// "Noch keine Antworten. Schreib die erste." under an article discussion's header while its
/// thread has no reply (ChatHeaderRoots.empty, #320).
private struct EmptyDiscussionNote: View {
    let rootEventID: String
    @ObservedObject private var roots = ChatHeaderRoots.shared

    var body: some View {
        if roots.empty.contains(rootEventID) {
            Text("Noch keine Antworten. Schreib die erste.")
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
