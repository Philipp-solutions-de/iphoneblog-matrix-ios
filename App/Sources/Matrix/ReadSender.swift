//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Reading, on its way to the server** (ios#551). Whatever reads something, a post on screen, a
// menu, "Alles gelesen", goes through here: ChatNews says which receipts that is, ReadState shows
// it read at once, and this sends them and deals with what the server did not take.

import Foundation
#if canImport(IBChatKit)
import IBChatKit
#endif

@MainActor
final class ReadSender {
    typealias Send = @MainActor (_ roomID: String, _ receipt: ChatNews.Receipt, _ isPrivate: Bool) async throws -> Void

    init(userID: String, store: ChatNewsStore, state: ReadState, defaults: UserDefaults = .standard, send: @escaping Send,
         isRefused: @escaping (Error) -> Bool, clearRoomMark: @escaping @MainActor (_ roomID: String) async throws -> Void,
         clearThreadMark: @escaping @MainActor (_ roomID: String, _ root: String) async -> Void) { }

    func read(_ reading: ChatNews.Reading, roomID: String, date: Date? = nil, isPrivate: Bool = false) async { }
    func sendWaiting() async { }
    static func stored(for userID: String, in defaults: UserDefaults) -> ChatReceiptQueue { ChatReceiptQueue() }
    static func forgetAll(in defaults: UserDefaults = .standard) { }
}
