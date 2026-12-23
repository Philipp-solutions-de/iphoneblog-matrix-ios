//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **What ChatNews needs to know, from the server's answers** (ios#551): the latest posts, the
// threads, this account's receipts, joins and flags of every room. Pure: an answer goes in, the
// rooms change, and what is still missing comes out as `Need`s, which the app's ChatNewsSync
// fetches. Nothing here guesses: a time that is not known stays nil (ChatNews says `unknown`).

import Foundation

public nonisolated struct ChatNewsFeed {
    /// What to ask the server next.
    public nonisolated enum Need: Hashable, Sendable {
        /// The room's events before `from`: the read position, or the last event known before a
        /// gap, is not among the ones here.
        case older(room: String, from: String)
        /// A page of the room's threads, by the latest reply.
        case threads(room: String, from: String?)
        /// A thread's replies: its latest one is not read.
        case replies(room: String, root: String, from: String?)
        /// The server time of an event a receipt is on.
        case time(room: String, event: String)
        /// My member event before this one: a new name or picture is a new event too.
        case joined(room: String, event: String)
    }

    public private(set) var account: ChatNews.Account
    public private(set) var rooms: [String: ChatNews.Room] = [:]
    /// The newest event's server time in any room: the start line's time (C53).
    public private(set) var newestEvent: Date?

    public init(userID: String) { account = .init(userID: userID) }

    /// The start line, once it is settled (`ChatReadBase`).
    public mutating func setReadBase(_ date: Date) { }

    // MARK: Answers

    /// An answer of the live connection (simplified sliding sync).
    public mutating func sync(_ json: [String: Any]) -> [Need] { [] }

    /// `/messages`, backwards.
    public mutating func older(_ json: [String: Any], room: String) -> [Need] { [] }

    /// `/threads?include=all`.
    public mutating func threads(_ json: [String: Any], room: String) -> [Need] { [] }

    /// `/relations/{root}/m.thread`, backwards.
    public mutating func replies(_ json: [String: Any], room: String, root: String) -> [Need] { [] }

    /// An event's server time; nil when the server says there is no such event (not when it could
    /// not be asked): the receipt's own time stands in.
    public mutating func time(_ date: Date?, of event: String) { }

    /// My member event `Need.joined` asked for.
    public mutating func joined(_ json: [String: Any], room: String) -> [Need] { [] }
}
