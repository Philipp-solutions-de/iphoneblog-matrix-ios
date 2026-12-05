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
    }

    func reset() {
        for timeline in timelines.values { timeline.stop() }
        timelines = [:]
        recent = []
        host = nil
        userID = nil
        OwnChatStyle.shared.bots = []
    }

    // MARK: Screens

    func roomScreen(roomID: String, host: ChatHost) -> AnyView {
        AnyView(OwnRoomScreen(timeline: timeline(roomID: roomID, threadRootEventID: nil, host: host), host: host, showsTitle: true))
    }

    func roomScreenUnderBar(roomID: String, host: ChatHost) -> AnyView {
        AnyView(OwnRoomScreen(timeline: timeline(roomID: roomID, threadRootEventID: nil, host: host), host: host, showsTitle: false))
    }

    /// The same timeline view, focused on the thread. The app's ThreadHeader sits above it
    /// (ResolvedThreadScreen), so it has no title of its own.
    func threadScreen(roomID: String, rootEventID: String, host: ChatHost) -> AnyView {
        AnyView(OwnRoomScreen(timeline: timeline(roomID: roomID, threadRootEventID: rootEventID, host: host), host: host, showsTitle: false))
    }

    func focus(roomID: String, eventID: String) {
        guard let host else { return }
        timeline(roomID: roomID, threadRootEventID: nil, host: host).focus(eventID: eventID)
    }

    func focus(roomID: String, threadRootEventID: String, eventID: String) {
        guard let host else { return }
        timeline(roomID: roomID, threadRootEventID: threadRootEventID, host: host).focus(eventID: eventID)
    }

    func setBots(_ ids: Set<String>) { OwnChatStyle.shared.bots = ids }

    // MARK: Threads (two-threads)

    // two-threads: the Threads list across the #one rooms (App/Sources/OwnChat/Threads/).
    func threadsScreen(host: ChatHost) -> AnyView {
        AnyView(ContentUnavailableView("Threads", systemImage: "bubble.left.and.bubble.right",
                                       description: Text("Die Thread-Liste kommt in „two“ mit dem nächsten Build."))
            .accessibilityIdentifier("two.threads.placeholder"))
    }

    // two-threads: the "Threads" row with the count of threads that have news.
    func threadsEntry(host: ChatHost, open: @escaping () -> Void) -> AnyView { AnyView(EmptyView()) }

    // two-threads: the threads the reader takes part in. Für dich reads Element's until then.
    func involvedThreads() -> AnyPublisher<[InvolvedThread], Never> { Just([]).eraseToAnyPublisher() }

    // two-threads: mark these threads seen on this device.
    func markThreadsSeen(_ threads: [InvolvedThread]) {}

    // two-threads: thread names as titles in the Threads list and the thread header.
    func setThreadNames(_ names: [String: String]) {}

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
}
