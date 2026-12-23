//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Where the marks' data comes from** (ios#551). The SDK knows neither every thread nor another
// device's reading of one, so the app asks the server itself: one sliding sync request with timeout
// 0 each time the SDK's own sync has brought something, then only what that answer leaves open
// (older posts, the thread list, a thread's replies, an event's time). It sends nothing but the
// start line, once per account (C53).

import Foundation
#if canImport(IBChatKit)
import IBChatKit
#endif

@MainActor
final class ChatNewsLoader {
    typealias API = @MainActor (_ method: String, _ path: String, _ body: Data?) async throws -> Data

    init(userID: String, store: ChatNewsStore, api: @escaping API, status: @escaping (Error) -> Int?,
         clock: @escaping () -> Date = Date.init,
         threadFlags: @escaping (_ roomID: String, _ content: [String: Any]) -> Void) { }

    func refresh() async { }
    func stop() { }
}

/// **Read on another device**, behind one seam so that the way of noticing can change without the
/// marks: it is told when dots appear and whether the app is in front, and calls back per place.
@MainActor
protocol ReadElsewhereSource: AnyObject {
    func dotsChanged()
    func setInFront(_ inFront: Bool)
}

/// The SDK's own sync carries every receipt of this account into its store but reports none, so
/// while a dot shows and the app is in front, the store is looked at every few seconds. No request.
@MainActor
final class StoreLook: ReadElsewhereSource {
    init(every pause: Duration = .seconds(3), places: @escaping @MainActor () -> [ChatNewsStore.Place],
         look: @escaping @MainActor (ChatNewsStore.Place) async -> Void) { }

    func dotsChanged() { }
    func setInFront(_ inFront: Bool) { }
}
