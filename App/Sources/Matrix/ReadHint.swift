//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **A thread marked "ungelesen" on another device** (ios#551, C43). The mark is one entry in its
// room's account data, and the SDK does not report that one. So whoever sets or clears a mark also
// overwrites one small entry of the whole account, `de.iphoneblog.read_hint` with `{"ts": <ms>}`:
// "something changed, look again". The SDK's sync brings it into the store on this device, where
// it is looked at every few seconds, without a request. The room's entry stays the truth.

import Foundation

@MainActor
final class ReadHint {
    nonisolated static let eventType = "de.iphoneblog.read_hint"

    /// The hint in the SDK's store; nil when there is none.
    private let stored: @MainActor () async -> Int?
    private let write: @MainActor (Int) async throws -> Void
    /// Another device changed a mark: ask the server.
    private let changed: @MainActor () -> Void
    private let pause: Duration
    private let clock: () -> Date

    private var actions = 0, hasNews = false
    /// The last hint written here, the last one an answer brought, the last one in the store.
    private var own: Int?, brought: Int?, seen: Int?
    private var inFront = false
    private var looking: Task<Void, Never>?

    init(every pause: Duration = .seconds(3), clock: @escaping () -> Date = Date.init, stored: @escaping @MainActor () async -> Int?,
         write: @escaping @MainActor (Int) async throws -> Void, changed: @escaping @MainActor () -> Void) {
        self.pause = pause
        self.clock = clock
        self.stored = stored
        self.write = write
        self.changed = changed
    }

    // MARK: Written here

    /// Everything one action of the reader does; actions that overlap count as one.
    func action(_ work: @MainActor () async -> Void) async {
        actions += 1
        await work()
        actions -= 1
        guard actions == 0, hasNews else { return }
        hasNews = false
        // Different is what the others look for; their clocks and this one need not agree.
        let ts = max(Int(clock().timeIntervalSince1970 * 1000), (own ?? 0) + 1)
        own = ts
        // Not worth a word or another try: the mark itself is written, and the others find it with
        // their next request.
        try? await write(ts)
    }

    /// A thread's mark was set or cleared on the server.
    func markWritten() { hasNews = true }

    // MARK: Written elsewhere

    /// The marks' own request brought this hint, and with it every mark set before it.
    func answered(_ ts: Int) { brought = ts }

    func setInFront(_ inFront: Bool) {
        self.inFront = inFront
        guard inFront, looking == nil else { return }
        looking = Task { [weak self] in
            // What is there at the first look is old: the app has just started or come back, and
            // asks the server anyway.
            var isFirst = true
            while let self, self.inFront {
                let ts = await stored()
                if ts != seen, ts != own, ts != brought, !isFirst { changed() }
                seen = ts
                isFirst = false
                try? await Task.sleep(for: pause)
            }
            self?.looking = nil
        }
    }

    nonisolated static func ts(_ content: [String: Any]?) -> Int? { (content?["ts"] as? NSNumber)?.intValue }
}
