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

        public var room: String {
            switch self {
            case .older(let room, _), .threads(let room, _), .replies(let room, _, _), .time(let room, _), .joined(let room, _): room
            }
        }
    }

    public private(set) var account: ChatNews.Account
    public private(set) var rooms: [String: ChatNews.Room] = [:]
    /// The newest event's server time in any room: the start line's time (C53).
    public private(set) var newestEvent: Date?

    /// Server times fetched for receipts (`time`), and what the receipts say themselves.
    private var times: [String: Date] = [:]
    private var sent: [String: Date] = [:]
    /// Per room the last event known before a gap: loading stops there.
    private var gapStart: [String: Date] = [:]

    public init(userID: String) { account = .init(userID: userID) }

    /// The start line, once it is settled (`ChatReadBase`).
    public mutating func setReadBase(_ date: Date) { account.readBase = date }

    private var news: ChatNews { ChatNews(account: account) }

    // MARK: Answers

    /// An answer of simplified sliding sync.
    public mutating func sync(_ json: [String: Any]) -> [Need] {
        let extensions = json["extensions"] as? [String: Any]
        let data = extensions?["account_data"] as? [String: Any]
        for item in data?["global"] as? [[String: Any]] ?? [] { apply(accountData: item) }

        var needs: [Need] = []
        let receipts = (extensions?["receipts"] as? [String: Any])?["rooms"] as? [String: [String: Any]] ?? [:]
        let answers = json["rooms"] as? [String: [String: Any]] ?? [:]
        for (id, answer) in answers where answer["invite_state"] == nil { needs += apply(answer, room: id, receipts: receipts[id]) }
        for (id, event) in receipts where answers[id] == nil && rooms[id] != nil { needs += apply(receipts: event, room: id) }
        for (id, items) in data?["rooms"] as? [String: [[String: Any]]] ?? [:] { apply(roomData: items, room: id) }
        return needs
    }

    /// `/messages`, backwards.
    public mutating func older(_ json: [String: Any], room id: String) -> [Need] {
        guard rooms[id] != nil else { return [] }
        let events = json["chunk"] as? [[String: Any]] ?? []
        for event in events.reversed() { add(event, to: id) }
        resolveTimes(id)
        // A page may hold no post and still not be the last one: only a missing `end` ends the room.
        guard let end = json["end"] as? String, events.compactMap(Self.date).min().map({ $0 > stop(id) }) ?? true else {
            gapStart[id] = nil
            return []
        }
        return [.older(room: id, from: end)]
    }

    /// `/threads?include=all`.
    public mutating func threads(_ json: [String: Any], room id: String) -> [Need] {
        guard rooms[id] != nil else { return [] }
        var needs: [Need] = [], last: Date?
        for event in json["chunk"] as? [[String: Any]] ?? [] {
            let relations = (event["unsigned"] as? [String: Any])?["m.relations"] as? [String: Any]
            guard let root = event["event_id"] as? String,
                  let latest = (relations?["m.thread"] as? [String: Any])?["latest_event"] as? [String: Any],
                  let date = Self.date(latest) else { continue }
            add(latest, to: id, root: root)
            last = date
            if let room = rooms[id], date > news.readDate(root: root, in: room) { needs.append(.replies(room: id, root: root, from: nil)) }
        }
        guard let next = json["next_batch"] as? String, let room = rooms[id] else { return needs }
        // Nothing older can be new: read by one receipt for all, before my join, or quiet for long.
        let all = room.receipts.filter { $0.scope == .unthreaded }.compactMap(\.time)
        let quiet = account.readBase.map { $0 - ChatNews.lookBack }
        let line = (all + [room.joined, quiet].compactMap(\.self)).max() ?? .distantPast
        if last.map({ $0 > line }) ?? true { needs.append(.threads(room: id, from: next)) }
        return needs
    }

    /// `/relations/{root}/m.thread`, backwards.
    public mutating func replies(_ json: [String: Any], room id: String, root: String) -> [Need] {
        let events = json["chunk"] as? [[String: Any]] ?? []
        for event in events.reversed() { add(event, to: id, root: root) }
        resolveTimes(id)
        guard let room = rooms[id], let next = json["next_batch"] as? String,
              events.compactMap(Self.date).min().map({ $0 > news.readDate(root: root, in: room) }) ?? true else { return [] }
        return [.replies(room: id, root: root, from: next)]
    }

    /// An event's server time; nil when the server says there is no such event (not when it could
    /// not be asked): the receipt's own time stands in.
    public mutating func time(_ date: Date?, of event: String) {
        times[event] = date ?? sent[event]
        for id in rooms.keys { resolveTimes(id) }
    }

    /// My member event `Need.joined` asked for.
    public mutating func joined(_ json: [String: Any], room id: String) -> [Need] {
        guard rooms[id] != nil else { return [] }
        if let before = Self.memberBefore(json) { return [.joined(room: id, event: before)] }
        rooms[id]?.joined = Self.date(json)
        return []
    }

    // MARK: A room

    private mutating func apply(_ answer: [String: Any], room id: String, receipts: [String: Any]?) -> [Need] {
        /// The last event known, when I was in the room already.
        let known = rooms[id].flatMap { $0.isMember ? Self.newest($0) : nil }
        var needs: [Need] = []
        if rooms[id] == nil { rooms[id] = .init(id: id, joined: nil) }
        rooms[id]?.isMember = true
        for event in answer["required_state"] as? [[String: Any]] ?? []
        where event["type"] as? String == "m.room.member" && event["state_key"] as? String == account.userID {
            needs += apply(member: event, room: id)
        }
        let events = answer["timeline"] as? [[String: Any]] ?? []
        for event in events { add(event, to: id) }
        if let receipts { needs += apply(receipts: receipts, room: id) }
        resolveTimes(id)
        guard rooms[id]?.isMember == true else { return needs }

        let isLimited = answer["limited"] as? Bool == true, isInitial = answer["initial"] as? Bool == true
        guard isLimited || isInitial || known == nil else { return needs }
        gapStart[id] = nil
        if isLimited, let from = answer["prev_batch"] as? String, let oldest = events.compactMap(Self.date).min() {
            gapStart[id] = known
            if oldest > stop(id) { needs.append(.older(room: id, from: from)) } else { gapStart[id] = nil }
        }
        needs.append(.threads(room: id, from: nil))
        return needs
    }

    /// The room's own timeline is needed back to here.
    private func stop(_ id: String) -> Date {
        guard let room = rooms[id] else { return .distantFuture }
        return max(news.readDate(root: nil, in: room), gapStart[id] ?? .distantPast)
    }

    private static func newest(_ room: ChatNews.Room) -> Date? {
        (room.posts.map(\.date) + room.threads.flatMap { $0.replies.map(\.date) }).max()
    }

    private mutating func apply(member event: [String: Any], room id: String) -> [Need] {
        guard (event["content"] as? [String: Any])?["membership"] as? String == "join" else {
            rooms[id]?.isMember = false
            rooms[id]?.joined = nil
            return []
        }
        guard let before = Self.memberBefore(event) else {
            rooms[id]?.joined = Self.date(event)
            return []
        }
        return rooms[id]?.joined == nil ? [.joined(room: id, event: before)] : []
    }

    /// The member event before this one, when I was in the room already: this one is a new name
    /// or picture.
    private static func memberBefore(_ event: [String: Any]) -> String? {
        let unsigned = event["unsigned"] as? [String: Any]
        guard (unsigned?["prev_content"] as? [String: Any])?["membership"] as? String == "join" else { return nil }
        return unsigned?["replaces_state"] as? String
    }

    // MARK: Receipts and account data

    private mutating func apply(receipts event: [String: Any], room id: String) -> [Need] {
        var needs: [Need] = []
        for (eventID, types) in event["content"] as? [String: [String: Any]] ?? [:] {
            for type in ["m.read", "m.read.private"] {
                guard let mine = (types[type] as? [String: Any])?[account.userID] as? [String: Any] else { continue }
                let scope: ChatNews.Scope = switch mine["thread_id"] as? String {
                case nil: .unthreaded
                case "main": .main
                case let root?: .thread(root)
                }
                if let ts = mine["ts"] as? NSNumber { sent[eventID] = Date(timeIntervalSince1970: ts.doubleValue / 1000) }
                guard rooms[id]?.receipts.contains(where: { $0.scope == scope && $0.eventID == eventID }) == false else { continue }
                let time = time(of: eventID, room: id)
                rooms[id]?.receipts.append(.init(scope, eventID: eventID, time: time))
                if time == nil { needs.append(.time(room: id, event: eventID)) }
            }
        }
        prune(id)
        return needs
    }

    private func time(of eventID: String, room id: String) -> Date? {
        if let known = times[eventID] { return known }
        guard let room = rooms[id] else { return nil }
        return room.posts.first { $0.id == eventID }?.date ?? room.threads.lazy.flatMap(\.replies).first { $0.id == eventID }?.date
    }

    private mutating func resolveTimes(_ id: String) {
        guard let room = rooms[id] else { return }
        for (index, receipt) in room.receipts.enumerated() where receipt.time == nil {
            let known = time(of: receipt.eventID, room: id)
            rooms[id]?.receipts[index].time = known
        }
        prune(id)
    }

    /// Per scope the furthest receipt, and those whose time is not known yet.
    private mutating func prune(_ id: String) {
        guard let receipts = rooms[id]?.receipts else { return }
        var furthest: [ChatNews.Scope: Date] = [:]
        for receipt in receipts { if let time = receipt.time { furthest[receipt.scope] = max(time, furthest[receipt.scope] ?? .distantPast) } }
        rooms[id]?.receipts = receipts.filter { $0.time == nil || $0.time == furthest[$0.scope] }
    }

    private mutating func apply(accountData item: [String: Any]) {
        let content = item["content"] as? [String: Any]
        switch item["type"] as? String {
        case "m.ignored_user_list": account.ignored = Set((content?["ignored_users"] as? [String: Any] ?? [:]).keys)
        case "de.iphoneblog.read_base": if let ts = content?["ts"] as? NSNumber { account.readBase = Date(timeIntervalSince1970: ts.doubleValue / 1000) }
        default: break
        }
    }

    private mutating func apply(roomData items: [[String: Any]], room id: String) {
        // Not in the room list of this answer: known by its data only, not as a member.
        if rooms[id] == nil { rooms[id] = .init(id: id, joined: nil, isMember: false) }
        for item in items {
            let content = item["content"] as? [String: Any]
            switch item["type"] as? String {
            case "m.marked_unread": rooms[id]?.isMarkedUnread = content?["unread"] as? Bool == true
            case "de.iphoneblog.marked_unread_threads":
                let roots = Set((content?["roots"] as? [Any] ?? []).compactMap { $0 as? String }.filter { $0.hasPrefix("$") })
                for root in roots { ensureThread(root, in: id) }
                for (index, thread) in (rooms[id]?.threads ?? []).enumerated() {
                    rooms[id]?.threads[index].isMarkedUnread = roots.contains(thread.root)
                }
            default: break
            }
        }
    }

    // MARK: Events

    private enum Place { case main(Int), thread(Int, Int) }

    private func place(of eventID: String, in room: ChatNews.Room) -> Place? {
        if let index = room.posts.lastIndex(where: { $0.id == eventID }) { return .main(index) }
        for (thread, value) in room.threads.enumerated() {
            if let index = value.replies.lastIndex(where: { $0.id == eventID }) { return .thread(thread, index) }
        }
        return nil
    }

    private mutating func ensureThread(_ root: String, in id: String) {
        guard rooms[id]?.threads.contains(where: { $0.root == root }) == false else { return }
        rooms[id]?.threads.append(.init(root: root, replies: []))
    }

    private mutating func delete(_ eventID: String, in id: String) {
        guard let room = rooms[id] else { return }
        switch place(of: eventID, in: room) {
        case .main(let index): rooms[id]?.posts[index].isDeleted = true
        case .thread(let thread, let index): rooms[id]?.threads[thread].replies[index].isDeleted = true
        case nil: break
        }
    }

    /// `root`: the thread it came from, when the request says so (a deleted reply does not).
    private mutating func add(_ event: [String: Any], to id: String, root known: String? = nil) {
        guard let room = rooms[id], let eventID = event["event_id"] as? String, let date = Self.date(event) else { return }
        newestEvent = max(newestEvent ?? date, date)
        let content = event["content"] as? [String: Any] ?? [:]
        let isDeleted = (event["unsigned"] as? [String: Any])?["redacted_because"] != nil
        if place(of: eventID, in: room) != nil {
            if isDeleted { delete(eventID, in: id) }
            return
        }
        if event["type"] as? String == "m.room.redaction", let target = content["redacts"] as? String ?? event["redacts"] as? String {
            delete(target, in: id)
        }

        let relation = content["m.relates_to"] as? [String: Any], target = relation?["event_id"] as? String
        var root = known, isAbout = false
        switch relation?["rel_type"] as? String {
        case "m.thread": root = target
        case "m.annotation", "m.replace":
            isAbout = true
            guard root == nil else { break }
            // It belongs where its message is; where that is not known, it is left out: a main
            // receipt on a reaction in a thread is refused.
            switch target.flatMap({ place(of: $0, in: room) }) {
            case .main: break
            case .thread(let thread, _): root = room.threads[thread].root
            case nil: return
            }
        default: break
        }

        let sender = event["sender"] as? String ?? ""
        let isMessage = event["state_key"] == nil && !isAbout && Self.messageTypes.contains(event["type"] as? String ?? "")
        let post = ChatNews.Post(id: eventID, sender: sender, date: date, root: root, kind: isMessage ? .message : .other,
                                 isImported: content["de.iphoneblog.imported"] is [String: Any] || sender.hasPrefix("@slack_"),
                                 isDeleted: isDeleted, mentionsMe: isMessage && sender != account.userID && mentionsMe(content))
        if let root {
            ensureThread(root, in: id)
            guard let index = rooms[id]?.threads.firstIndex(where: { $0.root == root }) else { return }
            Self.insert(post, into: &rooms[id]!.threads[index].replies) // swiftlint:disable:this force_unwrapping
        } else {
            Self.insert(post, into: &rooms[id]!.posts) // swiftlint:disable:this force_unwrapping
        }
    }

    /// By time, after those of the same time.
    private static func insert(_ post: ChatNews.Post, into posts: inout [ChatNews.Post]) {
        let index = (posts.lastIndex { $0.date <= post.date }).map { $0 + 1 } ?? 0
        posts.insert(post, at: index)
    }

    private static func date(_ event: [String: Any]) -> Date? {
        (event["origin_server_ts"] as? NSNumber).map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }
    }

    private func mentionsMe(_ content: [String: Any]) -> Bool {
        if let mentions = content["m.mentions"] as? [String: Any] {
            return mentions["room"] as? Bool == true || (mentions["user_ids"] as? [String])?.contains(account.userID) == true
        }
        // Older clients name nobody: the pill's link does.
        return (content["formatted_body"] as? String)?.contains("matrix.to/#/\(account.userID)") == true
    }

    /// What can be a post. Older pages ask for these alone: a big room has hundreds of joins,
    /// invitations and power levels between two posts.
    public static let messageTypes: Set<String> = [
        "m.room.message", "m.room.encrypted", "m.sticker", "m.poll.start", "org.matrix.msc3381.poll.start",
    ]
}

/// **Which mentions the server lists** (`/notifications?only=highlight`), by the account's push
/// rules: a rule of the user's own runs before the server's and can take the highlight away.
public nonisolated struct ChatHighlightRules: Equatable, Sendable {
    public init(_ rules: [String: Any]) { }

    /// Whether a mention in this thread is on that list.
    public func reach(room: String, root: String) -> Bool { true }
}
