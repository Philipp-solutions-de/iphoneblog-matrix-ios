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
        await work()
    }

    /// A thread's mark was set or cleared on the server.
    func markWritten() { }

    // MARK: Written elsewhere

    /// The marks' own request brought this hint, and with it every mark set before it.
    func answered(_ ts: Int) { }

    func setInFront(_ inFront: Bool) { }

    nonisolated static func ts(_ content: [String: Any]?) -> Int? { (content?["ts"] as? NSNumber)?.intValue }
}
