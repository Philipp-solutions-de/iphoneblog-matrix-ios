// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
//
// The one entry #two's provider (OwnChatScreens) calls for threads. It keeps one
// OwnThreadsStore per signed-in account; names and bots set before sign-in carry over.

import Combine
import SwiftUI

@MainActor
enum OwnThreads {
    /// The signed-in account's store; nil before `start(host:)`.
    private(set) static var store: OwnThreadsStore?
    private static let current = CurrentValueSubject<OwnThreadsStore?, Never>(nil)
    private static var userID: String?
    private static var names: [String: String] = [:]
    private static var bots: Set<String> = []
    private static var deleted: Set<String> = []

    /// Call from the provider's `start(host:)`: one store per account.
    static func start(host: ChatHost) {
        guard userID != host.userID || store == nil else { return }
        let new = OwnThreadsStore(client: host.client, ownUserID: host.userID)
        new.names = names
        new.bots = bots
        new.deleted = deleted
        store = new
        userID = host.userID
        current.send(new)
    }

    /// A store handed in directly (tests: a store without a client).
    static func use(_ new: OwnThreadsStore?) {
        new?.names = names
        new?.bots = bots
        new?.deleted = deleted
        store = new
        userID = nil
        current.send(new)
    }

    /// Signing out: nothing of the last account stays.
    static func reset() {
        store = nil
        userID = nil
        current.send(nil)
    }

    /// `threadsScreen(host:)`: the Threads list; a tap opens the thread through the host.
    static func screen(host: ChatHost) -> AnyView {
        guard let store else { return AnyView(ProgressView()) }
        return AnyView(OwnThreadsListView(store: store) { [weak host] entry in
            host?.openThread(roomID: entry.roomID, rootEventID: entry.rootEventID)
        })
    }

    /// `threadsEntry(host:open:)`: the "Threads" row with the count of threads with news.
    static func entry(host: ChatHost, open: @escaping () -> Void) -> AnyView {
        guard let store else { return AnyView(EmptyView()) }
        return AnyView(OwnThreadsEntryRow(store: store, open: open))
    }

    /// The Threads row in tab "two"'s stack: it pushes the Threads list. Nothing before sign-in.
    static func entryLink() -> AnyView {
        guard let store else { return AnyView(EmptyView()) }
        return AnyView(OwnThreadsEntryLink(store: store))
    }

    /// `involvedThreads()`: your threads, newest activity first. Starts the thread lists.
    static func involved() -> AnyPublisher<[InvolvedThread], Never> {
        current
            .map { store -> AnyPublisher<[InvolvedThread], Never> in
                guard let store else { return Just([]).eraseToAnyPublisher() }
                Task { await store.start() }
                return store.$involved.eraseToAnyPublisher()
            }
            .switchToLatest()
            .eraseToAnyPublisher()
    }

    /// `markThreadsSeen(_:)`: these threads count as seen now, on this device.
    static func markSeen(_ threads: [InvolvedThread]) {
        for thread in threads { markSeen(roomID: thread.roomID, rootEventID: thread.rootEventID) }
    }

    /// For #two's thread screen: call when a thread opens and when it closes, as tab "one" does.
    static func markSeen(roomID: String, rootEventID: String) {
        if let store {
            store.markSeen(roomID: roomID, rootEventID: rootEventID)
        } else {
            OwnThreadSeen().markSeen(roomID: roomID, rootEventID: rootEventID)
        }
    }

    /// `setThreadNames(_:)`: names by `roomID|rootEventID`, the thread's title in the list.
    static func setNames(_ new: [String: String]) {
        names = new
        store?.names = new
    }

    /// `setBots(_:)`: the accounts the chat server lists as bots. The list itself shows no Bot
    /// mark (tab "one" shows none there); other #two views ask `isBot(_:)`.
    static func setBots(_ ids: Set<String>) {
        bots = ids
        store?.bots = ids
    }

    static func isBot(_ userID: String) -> Bool { bots.contains(userID) }

    /// `setDeletedAccounts(_:)`: accounts their owners deleted, "Gelöschtes Konto" in the list.
    static func setDeleted(_ ids: Set<String>) {
        deleted = ids
        store?.deleted = ids
    }

    /// The app's way to fetch a thread's name (`setThreadNameLoader`); the name comes back
    /// through `setNames`.
    static var nameLoader: ((_ roomID: String, _ rootEventID: String) -> Void)?

    /// Asks the app for a thread's name: a thread that opens, a thread card that appears.
    static func loadName(roomID: String, rootEventID: String) {
        nameLoader?(roomID, rootEventID)
    }

    /// For #two's thread summaries under a message: replies, last reply, server count.
    static func summary(roomID: String, rootEventID: String) -> OwnThreadSummary? {
        store?.summaries[OwnThreadsStore.key(roomID, rootEventID)]
    }
}

#endif
