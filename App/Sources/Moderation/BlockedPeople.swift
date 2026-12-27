//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Who this account blocked: one list for the whole app** (ios#609). Matrix's ignore list, as the
// SDK holds it. A block or an unblock made on another device (the web chat, a second phone)
// comes with the sync, one made here comes from SessionModeration, and both go out to every place
// that leaves blocked people out: the comments under an article, Für dich (its mentions and the
// open catch-up view), the dots and numbers, a thread's faces and the Threads list. Before, only
// the dots followed a block from elsewhere; the rest waited for the next start.
//
// At the start the list is the one the SDK kept on this device (`client.ignoredUsers()` reads its
// store, not the server), so the app never starts as if nobody were blocked. A change neither
// sends a receipt nor touches an open room or a draft: the places only filter what they show.

import Combine
import Foundation
import IBChatKit
import MatrixRustSDK

@MainActor
final class BlockedPeople: ObservableObject {
    @Published private(set) var ids: Set<String> = []
    /// False until the SDK has said its list once in this run (its store or the sync).
    private(set) var isKnown = false

    /// Everything that leaves blocked people out, told on every change (`fanOut`).
    private let tell: (Set<String>) -> Void

    init(tell: @escaping (Set<String>) -> Void = BlockedPeople.fanOut) { self.tell = tell }

    /// A new list from the SDK (its store, its listener) or from a block made here.
    func take(_ ids: Set<String>) {
        let first = !isKnown
        isKnown = true
        guard first || ids != self.ids else { return }
        self.ids = ids
        tell(ids)
    }

    /// A block or unblock made here: shown at once, before the sync brings it back.
    func set(_ userID: String, blocked: Bool) {
        var ids = self.ids
        if blocked { ids.insert(userID) } else { ids.remove(userID) }
        take(ids)
    }

    /// Signed out: nobody's list stays.
    func forget() {
        isKnown = false
        guard !ids.isEmpty else { return }
        ids = []
        tell([])
    }

    /// The places that leave blocked people out. Für dich's mentions listen on their own
    /// (MentionsModel watches `$ids`); the catch-up view does too.
    static func fanOut(_ ids: Set<String>) {
        DiscussionStore.shared.setBlocked(ids)
        for screens in ChatScreens.all { screens.setBlockedAccounts(ids) }
    }

    // MARK: The SDK

    private var handle: TaskHandle?

    /// Reads the kept list, then follows the SDK's ignore list for this session. Returns once
    /// the kept list is in, so nothing from a blocked person counts at the start.
    func follow(_ client: Client) async {
        guard handle == nil else { return }
        handle = client.subscribeToIgnoredUsers(listener: Listener { [weak self] ids in
            Task { @MainActor in self?.take(Set(ids)) }
        })
        await takeKept { try await client.ignoredUsers() }
    }

    /// The longest the start waits for the kept list (PR 600: a start must never wait for good).
    static let keptWait: Duration = .seconds(1)

    /// The list the SDK kept on this device. It reads the device, not the server; still, it fails,
    /// is missing on a first sign-in or does not answer within `keptWait`, the start goes on and
    /// the list comes with the sync.
    func takeKept(within limit: Duration = BlockedPeople.keptWait, _ read: @escaping @Sendable () async throws -> [String]) async {
        // Not a task group: it would wait for a read that ignores its cancellation.
        let reading = Task { try? await read() }
        let kept = await Self.first(of: reading, within: limit)
        // The listener may have spoken first, with a newer list.
        if let kept, !isKnown { take(Set(kept)) }
    }

    private var askedAfterSync = false

    /// The sync runs for the first time: its list is the server's, also if the listener missed a
    /// change. Once per session, so a block made here a moment ago is not undone by an older answer.
    func syncRuns(_ client: Client) {
        guard !askedAfterSync else { return }
        askedAfterSync = true
        Task { [weak self] in
            guard let now = try? await client.ignoredUsers() else { return }
            self?.take(Set(now))
        }
    }

    /// The task's value, or nil once `limit` has passed; the task itself is left to end.
    private static func first(of task: Task<[String]?, Never>, within limit: Duration) async -> [String]? {
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var continuation: CheckedContinuation<[String]?, Never>?
            init(_ continuation: CheckedContinuation<[String]?, Never>) { self.continuation = continuation }
            func resume(_ value: [String]?) {
                lock.lock(); let c = continuation; continuation = nil; lock.unlock()
                c?.resume(returning: value)
            }
        }
        return await withCheckedContinuation { continuation in
            let once = Once(continuation)
            Task { once.resume(await task.value) }
            Task { try? await Task.sleep(for: limit); once.resume(nil) }
        }
    }

    func stop() {
        handle?.cancel()
        handle = nil
    }

    private final class Listener: IgnoredUsersListener, @unchecked Sendable {
        let onChange: ([String]) -> Void
        init(_ onChange: @escaping ([String]) -> Void) { self.onChange = onChange }
        func call(ignoredUserIds: [String]) { onChange(ignoredUserIds) }
    }
}
