// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import Combine
import MatrixRustSDK
import SwiftUI

/// Our own conversation views (tab "two"), the Element-free implementation of the app's
/// `ChatScreenProviding` (App/Sources/Bridge/ChatScreens.swift). Built on matrix-sdk-ui's
/// `Timeline` only; nothing here uses Element's frameworks (scripts/check-ownchat-clean.sh).
/// docs/architecture.md, "#two: our own chat views".
@MainActor
final class OwnChatScreens: ChatScreenProviding {
    private weak var host: ChatHost?
    private var userID: String?
    /// The timelines of the last rooms and threads opened, newest last: going back to one is
    /// instant. Older ones stop (`keep`).
    private var timelines: [String: OwnTimeline] = [:]
    private var recent: [String] = []
    private static let keep = 6

    func start(host: ChatHost) async throws {
        guard userID != host.userID else { return }
        reset()
        self.host = host
        userID = host.userID
        // A thread that opens or a card that appears asks the account for its name (ios#401).
        OwnThreads.nameLoader = { [weak host] roomID, rootEventID in
            host?.loadThreadName(roomID: roomID, rootEventID: rootEventID)
        }
        OwnThreads.start(host: host)
    }

    func reset() {
        for timeline in timelines.values { timeline.stop() }
        timelines = [:]
        recent = []
        host = nil
        userID = nil
        OwnChatStyle.shared.bots = []
        OwnChatStyle.shared.deleted = []
        OwnThreads.reset()
    }

    // MARK: Screens

    func roomScreen(roomID: String, host: ChatHost) -> AnyView {
        AnyView(OwnRoomScreen(timeline: timeline(roomID: roomID, threadRootEventID: nil, host: host), host: host, showsTitle: true))
    }

    /// The room under tab "two"'s room bar, with the "Threads" row on top: the way to the
    /// Threads list in "two" (in "one" it is the hub's row).
    func roomScreenUnderBar(roomID: String, host: ChatHost) -> AnyView {
        if OwnThreads.store == nil { OwnThreads.start(host: host) }
        return AnyView(VStack(spacing: 0) {
            OwnThreads.entryLink()
            OwnRoomScreen(timeline: timeline(roomID: roomID, threadRootEventID: nil, host: host), host: host, showsTitle: false)
        })
    }

    /// The start post on top, the replies below, the composer (OwnThreadScreen). The app's
    /// ThreadHeader sits above it (ResolvedThreadScreen), so it has no title of its own.
    func threadScreen(roomID: String, rootEventID: String, host: ChatHost) -> AnyView {
        AnyView(OwnThreadScreen(timeline: timeline(roomID: roomID, threadRootEventID: rootEventID, host: host),
                                host: host, rootEventID: rootEventID)
            .id(roomID + "|" + rootEventID))
    }

    func focus(roomID: String, eventID: String) {
        guard let host else { return }
        timeline(roomID: roomID, threadRootEventID: nil, host: host).focus(eventID: eventID)
    }

    func focus(roomID: String, threadRootEventID: String, eventID: String) {
        guard let host else { return }
        timeline(roomID: roomID, threadRootEventID: threadRootEventID, host: host).focus(eventID: eventID)
    }

    /// The bots, marked "Bot" in our rows; the threads keep them too.
    func setBots(_ ids: Set<String>) {
        OwnChatStyle.shared.bots = ids
        OwnThreads.setBots(ids)
    }

    func setDeletedAccounts(_ ids: Set<String>) {
        OwnChatStyle.shared.deleted = ids
        OwnThreads.setDeleted(ids)
    }

    // MARK: Threads (App/Sources/OwnChat/Threads/)

    /// The Threads list across the #one rooms: yours and every named one, newest activity first.
    /// A tap opens the thread through the host.
    func threadsScreen(host: ChatHost) -> AnyView {
        if OwnThreads.store == nil { OwnThreads.start(host: host) }
        return OwnThreads.screen(host: host)
    }

    /// The "Threads" row with the count of your threads that have news.
    func threadsEntry(host: ChatHost, open: @escaping () -> Void) -> AnyView {
        if OwnThreads.store == nil { OwnThreads.start(host: host) }
        return OwnThreads.entry(host: host, open: open)
    }

    /// The threads you wrote in, newest activity first ("Für dich").
    func involvedThreads() -> AnyPublisher<[InvolvedThread], Never> { OwnThreads.involved() }

    /// Nothing: "Gelesen" in Für dich sends receipts, and only receipts read a thread (ReadState,
    /// ios#412), as in tab "one".
    func markThreadsSeen(_ threads: [InvolvedThread]) {}

    /// Thread names by `roomID|rootEventID`: titles in the Threads list; a named thread joins it.
    func setThreadNames(_ names: [String: String]) { OwnThreads.setNames(names) }


    /// The hook our room rows call to open a thread (a tap on a message or on its thread
    /// summary): asks for the thread's name, then opens it through the host, which pushes the
    /// thread screen in tab "two".
    static func openThread(roomID: String, rootEventID: String, host: ChatHost) {
        OwnThreads.loadName(roomID: roomID, rootEventID: rootEventID)
        host.openThread(roomID: roomID, rootEventID: rootEventID)
    }

    // MARK: Timelines

    /// The timeline of a room or a thread: the kept one, else a new one that starts at once.
    private func timeline(roomID: String, threadRootEventID: String?, host: ChatHost) -> OwnTimeline {
        if self.host == nil { self.host = host }
        let key = roomID + "|" + (threadRootEventID ?? "")
        recent.removeAll { $0 == key }
        recent.append(key)
        if let kept = timelines[key] { return kept }
        let timeline = OwnTimeline(roomID: roomID, threadRootEventID: threadRootEventID, host: host)
        timelines[key] = timeline
        Task { await timeline.start() }
        while recent.count > Self.keep {
            let old = recent.removeFirst()
            timelines.removeValue(forKey: old)?.stop()
        }
        return timeline
    }
}

/// What every row of our views needs to know beside its item: the bots, marked "Bot".
@MainActor
final class OwnChatStyle: ObservableObject {
    static let shared = OwnChatStyle()
    @Published var bots: Set<String> = []
    /// Accounts their owners deleted: "Gelöschtes Konto" and the letter avatar (DeletedAccounts).
    @Published var deleted: Set<String> = []

    /// The name a row shows for a sender.
    func name(_ userID: String, given: String?) -> String? {
        DeletedAccounts.name(for: userID, given: given, deleted: deleted)
    }
}

#endif
