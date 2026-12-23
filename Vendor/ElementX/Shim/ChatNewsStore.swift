//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **The marks every screen shows** (ios#551): one answer for room tiles, the room bar, the Foyer,
// "Threads", the thread rows and the ends of a room. What the server said (ChatNewsFeed) with this
// device's own state on top: receipts it sent or found in the SDK's store, "ungelesen" flags, rooms
// set to Aus, hidden threads. The rule is ChatNews; nothing here decides what is new.

import Combine
import Foundation

@MainActor
public final class ChatNewsStore: ObservableObject {
    public static let shared = ChatNewsStore(around: .init())

    /// This device's own state. The app sets it at sign-in.
    public struct Around {
        /// How far one receipt reads, and its event where known.
        public var readUpTo: (_ roomID: String, _ scope: ChatNews.Scope) -> (date: Date, event: String?)?
        public var isMuted: (_ roomID: String) -> Bool
        public var isRoomMarked: (_ roomID: String) -> Bool
        /// The roots of the room's threads marked "ungelesen".
        public var markedThreads: (_ roomID: String) -> Set<String>
        public var isHidden: (_ roomID: String, _ root: String) -> Bool

        public init(readUpTo: @escaping (String, ChatNews.Scope) -> (date: Date, event: String?)? = { _, _ in nil },
                    isMuted: @escaping (String) -> Bool = { _ in false },
                    isRoomMarked: @escaping (String) -> Bool = { _ in false },
                    markedThreads: @escaping (String) -> Set<String> = { _ in [] },
                    isHidden: @escaping (String, String) -> Bool = { _, _ in false }) {
            self.readUpTo = readUpTo
            self.isMuted = isMuted
            self.isRoomMarked = isRoomMarked
            self.markedThreads = markedThreads
            self.isHidden = isHidden
        }
    }

    /// A room's own timeline (`root` nil) or a thread.
    public struct Place: Hashable, Sendable {
        public let roomID: String
        public let root: String?

        public init(roomID: String, root: String?) {
            self.roomID = roomID
            self.root = root
        }
    }

    public var around: Around
    /// The rooms as they stand, this device's state included.
    @Published public private(set) var rooms: [String: ChatNews.Room] = [:]

    public init(around: Around) { self.around = around }

    public func show(_ feed: ChatNewsFeed, rooms: Set<String>) { }
    public func refresh() { }
    public func forget() { }
    public func mark(roomID: String) -> ChatNews.Mark? { nil }
    public func mark(roomID: String, root: String) -> ChatNews.Mark? { nil }
    public func newCount(roomID: String, root: String?) -> Int? { nil }
    public func threadsMark(in roomIDs: Set<String>) -> ChatNews.Mark? { nil }
    public var placesWithNews: [Place] { [] }
    public func changes(for reading: ChatNews.Reading, roomID: String, date: Date? = nil) -> ChatNews.Changes { .init() }
}
