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
        /// The room's events before `from`: its newest ones do not settle its marks, or it opens.
        case older(room: String, from: String)
        /// A page of the room's threads, by the latest reply.
        case threads(room: String, from: String?)
        /// A thread's replies: its latest one is not read.
        case replies(room: String, root: String, from: String?)
        /// The server time of an event a receipt is on.
        case time(room: String, event: String)
        /// My member event before this one: a new name or picture is a new event too.
        case joined(room: String, event: String)
        /// The mentions of me in every room, the newest first.
        case mentions(from: String?)

        /// Empty for what is about every room.
        public var room: String {
            switch self {
            case .mentions: ""
            case .older(let room, _), .threads(let room, _), .replies(let room, _, _), .time(let room, _), .joined(let room, _): room
            }
        }
    }

    public private(set) var account: ChatNews.Account
    public private(set) var rooms: [String: ChatNews.Room] = [:]
    /// The newest event's server time in any room: the start line's time (C53).
    public private(set) var newestEvent: Date?
    /// The newest edit of a post, by the post, as far as the sync and the older pages told: the post may
    /// start a thread, and the SDK's list of threads does not hear of it.
    public nonisolated struct Edit: Equatable, Sendable {
        public let room: String
        public let event: String
        public let date: Date
    }
    public private(set) var edits: [String: Edit] = [:]
    /// Per room what the server said is deleted, by whomever, whether it is known here or not: the SDK
    /// can lose a deletion in a thread (`ChatDeletedReplies`, ios#577).
    public private(set) var deleted: [String: Set<String>] = [:]

    /// Server times fetched for receipts (`time`), and what the receipts say themselves.
    private var times: [String: Date] = [:]
    private var sent: [String: Date] = [:]
    /// **What is missing of a room's own posts**: those before `missingBefore`, back to `start`, the
    /// last event known before the gap (`distantPast` before the first load). Read from `from` on,
    /// but only when something depends on it (`ownPosts`).
    private struct Hole { var from: String, start: Date }
    private var holes: [String: Hole] = [:]
    /// Where a room's gaps began: what a thread here had by then may be deleted in them.
    private var deletions: [String: [Date]] = [:]
    /// Replies since then can be missing: the list of threads has not been read to its end since.
    private var unlisted: [String: Date] = [:]

    // What the list of threads leaves open (`missing`).
    private struct Topic: Hashable { let room: String, root: String? }
    private enum Mentions { case none, back(to: Date, next: String?), refused }
    private var mentions = Mentions.none
    /// Per thread its newest mention on the server's list, and the rooms' own ones.
    private var mentioned: [Topic: Date] = [:]
    private var ownMentions: [String: [String: Date]] = [:]
    private var highlights: ChatHighlightRules?
    /// Rooms (`root` nil) and threads somebody opened.
    private var wanted: Set<Topic> = []
    /// **My join behind each member event of mine**, as the server told it. That never changes, so it is
    /// asked for once and kept on the device (`joinsInUse`).
    public nonisolated struct Join: Codable, Equatable, Sendable {
        public var event: String, date: Date, wasInvited: Bool

        public init(event: String, date: Date, wasInvited: Bool) {
            self.event = event
            self.date = date
            self.wasInvited = wasInvited
        }
    }
    private var joins: [String: Join]
    /// Per room my newest member event: the join, or a new name or picture since.
    private var members: [String: String] = [:]
    /// Receipts whose event's time the server does not tell.
    private var timeless: Set<String> = []
    /// Up to this many threads are loaded at once: no more requests than the list of mentions, and
    /// their numbers are there.
    private static let few = 3

    public init(userID: String, joins: [String: Join] = [:]) {
        account = .init(userID: userID)
        self.joins = joins
    }

    /// What to keep of the joins: those of the rooms as they are now.
    public var joinsInUse: [String: Join] {
        let events = Set(members.values)
        return joins.filter { events.contains($0.key) }
    }

    /// The start line, once it is settled (`ChatReadBase`).
    public mutating func setReadBase(_ date: Date) { account.readBase = date }

    private var news: ChatNews { ChatNews(account: account) }

    // MARK: Answers

    /// What was open before this answer and is asked anew because of it: begun before a gap, it
    /// would seem to cover the gap too.
    public static func replaces(_ new: [Need], _ old: Need) -> Bool {
        new.contains { need in
            guard case .threads(let room, nil) = need else { return false }
            switch old {
            case .older(room, _), .threads(room, _), .mentions: return true
            default: return false
            }
        }
    }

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
        guard rooms[id] != nil, let hole = holes[id] else { return [] }
        let events = json["chunk"] as? [[String: Any]] ?? []
        for event in events.reversed() { add(event, to: id) }
        resolveTimes(id)
        // A page may hold no post and still not be the last one: only a missing `end` ends the room.
        let oldest = events.compactMap(Self.date).min()
        guard let end = json["end"] as? String, oldest.map({ $0 > hole.start }) ?? true else { close(id); return [] }
        holes[id]?.from = end
        if let oldest, let before = rooms[id]?.missingBefore {
            rooms[id]?.missingBefore = min(oldest, before)
            deletions[id]?.removeAll { $0 >= oldest }
        }
        guard let room = rooms[id], case .ask(let needs) = ownPosts(of: room) else { return [] }
        return needs
    }

    /// Every post of the room itself is here.
    private mutating func close(_ id: String) {
        holes[id] = nil
        deletions[id] = nil
        rooms[id]?.missingBefore = nil
    }

    /// `/threads?include=all`.
    public mutating func threads(_ json: [String: Any], room id: String) -> [Need] {
        guard rooms[id] != nil else { return [] }
        var listed: [(root: String, latest: Date, count: Int?, isWhole: Bool)] = []
        for event in json["chunk"] as? [[String: Any]] ?? [] {
            let about = ((event["unsigned"] as? [String: Any])?["m.relations"] as? [String: Any])?["m.thread"] as? [String: Any]
            guard let root = event["event_id"] as? String, let latest = about?["latest_event"] as? [String: Any],
                  let date = Self.date(latest) else { continue }
            // One reply is the whole thread, and so is what was complete when nothing came since.
            let known = rooms[id]?.threads.first { $0.root == root }
            let isKnown = known?.isPartial == false && known?.replies.contains { $0.id == latest["event_id"] as? String } == true
                && (holes[id] == nil || unlisted[id].map { date <= $0 } ?? true)
            add(latest, to: id, root: root)
            let count = about?["count"] as? Int
            listed.append((root, date, count, isKnown || count == 1))
        }
        resolveTimes(id)
        guard let room = rooms[id].map(Self.beforeAnyJoin) else { return [] }
        for (root, latest, count, isWhole) in listed {
            guard let index = room.threads.firstIndex(where: { $0.root == root }) else { continue }
            let isUnread = latest > news.readDate(root: root, in: room)
            rooms[id]?.threads[index].isPartial = !isWhole && isUnread
            rooms[id]?.threads[index].counted = count.map { count in
                let thread = room.threads[index]
                guard !isWhole, isUnread, let before = thread.counted else { return .init(replies: count, latest: latest) }
                let known = thread.replies.filter { $0.kind == .message && !$0.isDeleted && $0.date > before.latest }.count
                return .init(replies: count, latest: latest, isShort: before.isShort || count > before.replies + known)
            }
        }
        guard let next = json["next_batch"] as? String else { unlisted[id] = nil; return [] }
        // Nothing older can be new: read by one receipt for all, before my join, or quiet for long.
        let all = room.receipts.filter { $0.scope == .unthreaded }.compactMap(\.time)
        let quiet = account.readBase.map { $0 - ChatNews.lookBack }
        let line = (all + [room.joined, quiet].compactMap(\.self)).max() ?? .distantPast
        if listed.last.map({ $0.latest > line }) ?? true {
            // Only the join could end the list here, and it is not certain.
            var needs = [Need.threads(room: id, from: next)]
            if room.wasInvited == nil, let event = room.joinEvent, let joined = rooms[id]?.joined, let last = listed.last?.latest, last <= joined {
                needs.insert(.joined(room: id, event: event), at: 0)
            }
            return needs
        }
        unlisted[id] = nil
        return []
    }

    /// `/relations/{root}/m.thread`, backwards.
    public mutating func replies(_ json: [String: Any], room id: String, root: String) -> [Need] {
        let events = json["chunk"] as? [[String: Any]] ?? []
        for event in events.reversed() { add(event, to: id, root: root) }
        resolveTimes(id)
        guard let room = rooms[id], let next = json["next_batch"] as? String,
              events.compactMap(Self.date).min().map({ $0 > news.readDate(root: root, in: room) }) ?? true else {
            isComplete(id, root)
            return []
        }
        return [.replies(room: id, root: root, from: next)]
    }

    private mutating func isComplete(_ id: String, _ root: String) {
        guard let index = rooms[id]?.threads.firstIndex(where: { $0.root == root }) else { return }
        rooms[id]?.threads[index].isPartial = false
        rooms[id]?.threads[index].counted?.isShort = false
    }

    /// `/notifications?only=highlight`, the newest first.
    public mutating func mentions(_ json: [String: Any]) -> [Need] {
        let list = json["notifications"] as? [[String: Any]] ?? []
        var last = Date.distantPast
        for item in list {
            if let ts = item["ts"] as? NSNumber { last = Date(timeIntervalSince1970: ts.doubleValue / 1000) }
            guard let room = item["room_id"] as? String, let event = item["event"] as? [String: Any], let date = Self.date(event),
                  (event["unsigned"] as? [String: Any])?["redacted_because"] == nil else { continue }
            let relation = (event["content"] as? [String: Any])?["m.relates_to"] as? [String: Any]
            guard relation?["rel_type"] as? String == "m.thread", let root = relation?["event_id"] as? String else {
                if let id = event["event_id"] as? String { ownMentions[room, default: [:]][id] = date }
                continue
            }
            let place = Topic(room: room, root: root)
            mentioned[place] = max(mentioned[place] ?? date, date)
        }
        let next = json["next_token"] as? String
        mentions = .back(to: next == nil || list.isEmpty ? .distantPast : last, next: next)
        return []
    }

    // MARK: What the newest posts leave open

    /// Somebody opens the room (`root` nil) or the thread: all of its new posts are needed. Nil when
    /// they are here, or asked for already.
    /// - Parameter again: the reader asks for them by a tap, whatever was asked before.
    public mutating func want(room id: String, root: String?, again: Bool = false) -> Need? {
        guard wanted.insert(.init(room: id, root: root)).inserted || again, let room = rooms[id], news.isMissing(root, in: room) else { return nil }
        guard let root else { return holes[id].map { .older(room: id, from: $0.from) } }
        return .replies(room: id, root: root, from: nil)
    }

    /// The server said no for good: nothing more will come.
    public mutating func refused(_ need: Need) {
        switch need {
        case .older(let room, _): close(room)
        case .replies(let room, let root, _): isComplete(room, root)
        case .mentions: mentions = .refused
        case .time(_, let event):
            timeless.insert(event)
            time(nil, of: event)
        // As good as it gets: the member event known counts as the join.
        case .joined(let room, _): if rooms[room]?.wasInvited == nil { rooms[room]?.wasInvited = false }
        default: break
        }
    }

    /// What is still needed once everything asked for is here, to say of each room and thread whether
    /// it has news, and with a mention or not.
    public func missing() -> [Need] {
        var needs: [Need] = [], unsure: [Need] = [], isRoomUnsure = false
        for room in rooms.values where room.isMember {
            if let need = openJoin(of: room) { needs.append(need); continue }
            switch ownPosts(of: room) {
            case .nothing: break
            case .ask(let asked): needs += asked
            case .mentions: isRoomUnsure = true
            }
            for thread in room.threads {
                switch open(thread, in: room) {
                case .nothing: break
                case .ask(let asked): needs += asked
                case .mentions: unsure.append(.replies(room: room.id, root: thread.root, from: nil))
                }
            }
        }
        guard isRoomUnsure || !unsure.isEmpty else { return needs }
        switch mentions {
        case .none where unsure.count > Self.few: return needs + [.mentions(from: nil)]
        case .none where isRoomUnsure: return needs + [.mentions(from: nil)] + unsure
        case .back(_, let next?): return needs + [.mentions(from: next)]
        default: return needs + unsure
        }
    }

    /// Rooms that cannot be answered for yet.
    public var unanswered: Set<String> {
        Set(rooms.values.filter { room in
            func isOpen(_ open: Open) -> Bool { if case .nothing = open { false } else { true } }
            return room.isMember && (openJoin(of: room) != nil || isOpen(ownPosts(of: room)) || room.threads.contains { isOpen(open($0, in: room)) })
        }.map(\.id))
    }

    /// **Is it my join, or a new name?** (ios#599) Of a member event older than the timeline loaded, the
    /// server says that something was before it, not what. Until that is known it counts as the join
    /// (`wasInvited` nil), and is asked about only where that decides something: when not everything up
    /// to it is read anyway.
    private func openJoin(of room: ChatNews.Room) -> Need? {
        guard room.isMember, room.wasInvited == nil, let event = room.joinEvent, let date = room.joined else { return nil }
        let open = Self.beforeAnyJoin(room)
        let isOpen = news.readDate(root: nil, in: open) < date || room.threads.contains { thread in
            news.readDate(root: thread.root, in: open) < date
                && thread.replies.contains { (thread.isPartial || $0.date <= date) && news.state(of: $0, in: open) != .read }
        }
        return isOpen ? .joined(room: room.id, event: event) : nil
    }

    /// The room as if I had always been in it, while it is not certain when I joined.
    private static func beforeAnyJoin(_ room: ChatNews.Room) -> ChatNews.Room {
        guard room.wasInvited == nil else { return room }
        var room = room
        room.joined = .distantPast
        return room
    }

    private enum Open { case nothing, ask([Need]), mentions }

    /// The room's own posts: the newest one that is new for certain settles the dot, and the server's
    /// list says whether a mention is among the missing ones.
    private func ownPosts(of room: ChatNews.Room) -> Open {
        guard let hole = holes[room.id], let before = room.missingBefore else { return .nothing }
        let older = Open.ask([.older(room: room.id, from: hole.from)])
        // News in a thread here may have been deleted in the gap: that is written in the gap only.
        if deletions[room.id]?.contains(where: { before > $0 && hasNews(upTo: $0, in: room) }) == true { return older }
        guard news.isMissing(nil, in: room) else { return .nothing }
        let new = room.posts.filter { news.state(of: $0, in: room) == .new }
        // One from before the gap may be deleted in it, and is no answer.
        guard !wanted.contains(.init(room: room.id, root: nil)), new.contains(where: { $0.date >= before }),
              !new.contains(where: { $0.mentionsMe && $0.date < before }), highlights?.reach(room: room.id, root: nil) == true else { return older }
        switch mentions {
        case .refused: return older
        case .none: return .mentions
        case .back(let date, _):
            let read = news.readDate(root: nil, in: room)
            let isMentioned = ownMentions[room.id]?.contains { id, date in
                date > read && date <= before && !room.posts.contains { $0.id == id }
            }
            if isMentioned == true { return older }
            return date > read ? .mentions : .nothing
        }
    }

    private func hasNews(upTo line: Date, in room: ChatNews.Room) -> Bool {
        room.threads.contains { thread in thread.replies.contains { $0.date <= line && news.state(of: $0, in: room) == .new } }
    }

    private func open(_ thread: ChatNews.Thread, in room: ChatNews.Room) -> Open {
        let read = news.readDate(root: thread.root, in: room), place = Topic(room: room.id, root: thread.root)
        // Everything up to the newest reply is read, whatever is missing before it.
        guard thread.replies.contains(where: { $0.date > read }) else { return .nothing }
        let times = room.receipts.filter { $0.scope == .thread(thread.root) && $0.time == nil && !timeless.contains($0.eventID) }
            .map { Need.time(room: room.id, event: $0.eventID) }
        let all = Open.ask([.replies(room: room.id, root: thread.root, from: nil)])
        if !thread.isPartial, times.isEmpty { return .nothing }
        let states = thread.replies.map { news.state(of: $0, in: room) }
        guard thread.isPartial else { return states.contains(.unknown) ? .ask(times) : .nothing }
        // The newest reply that is new for certain settles the dot; without one the others decide.
        guard states.contains(.new) else { return states.contains(.unknown) && !times.isEmpty ? .ask(times) : all }
        guard !wanted.contains(place), highlights?.reach(room: room.id, root: thread.root) == true else { return all }
        switch mentions {
        case .refused: return all
        case .none: return .mentions
        case .back(let date, _):
            if let mention = mentioned[place], mention > read { return times.isEmpty ? all : .ask(times) }
            return date > read ? .mentions : .nothing
        }
    }

    /// An event's server time; nil when the server says there is no such event (not when it could
    /// not be asked): the receipt's own time stands in.
    public mutating func time(_ date: Date?, of event: String) {
        times[event] = date ?? sent[event]
        for id in rooms.keys { resolveTimes(id) }
    }

    /// My member event `Need.joined` asked for, with what was before it (`/context`).
    public mutating func joined(_ json: [String: Any], room id: String) -> [Need] {
        guard rooms[id] != nil else { return [] }
        guard let before = Self.memberBefore(json) else {
            note(join: json, room: id, invited: Self.wasInvited(json) ?? false)
            return []
        }
        // A new name: the join is older still. That matters only while not everything up to here is read.
        note(join: json, room: id, invited: nil)
        return rooms[id].flatMap(openJoin) == nil ? [] : [.joined(room: id, event: before)]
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
        // One not filled yet, or only in part, begins where it began.
        let start = known.map { min($0, holes[id]?.start ?? $0) } ?? .distantPast
        unlisted[id] = min(known ?? .distantPast, unlisted[id] ?? .distantFuture)
        if isLimited, let from = answer["prev_batch"] as? String {
            holes[id] = .init(from: from, start: start)
            if let room = rooms[id] { deletions[id] = (deletions[id] ?? []).filter { hasNews(upTo: $0, in: room) } + [known].compactMap(\.self) }
            rooms[id]?.missingBefore = events.compactMap(Self.date).min() ?? .distantFuture
            if let oldest = rooms[id]?.missingBefore, oldest <= start { close(id) }
        } else {
            close(id)
        }
        needs.append(.threads(room: id, from: nil))
        // Replies may be missing from now on, and mentions among them.
        mentions = .none
        return needs
    }

    private static func newest(_ room: ChatNews.Room) -> Date? {
        (room.posts.map(\.date) + room.threads.flatMap { $0.replies.map(\.date) }).max()
    }

    private mutating func apply(member event: [String: Any], room id: String) -> [Need] {
        guard (event["content"] as? [String: Any])?["membership"] as? String == "join" else {
            rooms[id]?.isMember = false
            rooms[id]?.joined = nil
            rooms[id]?.joinEvent = nil
            rooms[id]?.wasInvited = false
            members[id] = nil
            return []
        }
        let eventID = event["event_id"] as? String, last = members[id]
        members[id] = eventID
        if let known = eventID.flatMap({ joins[$0] }) { set(known, room: id); return [] }
        // The same one again, or a new name right after it while I am here: the join stays.
        if let room = rooms[id], let joined = room.joined, let last, let eventID, eventID == last || Self.replaced(event) == last {
            if eventID != last, let join = room.joinEvent, let wasInvited = room.wasInvited { joins[eventID] = .init(event: join, date: joined, wasInvited: wasInvited) }
            return []
        }
        guard let before = Self.memberBefore(event) else {
            note(join: event, room: id, invited: Self.wasInvited(event))
            return []
        }
        return rooms[id]?.joined == nil ? [.joined(room: id, event: before)] : []
    }

    /// Its time is known then for a receipt on it, too (ios#571): asked for first, everything in the
    /// room would be unknown until the answer.
    ///
    /// `invited` nil: it may be a new name as well.
    private mutating func note(join event: [String: Any], room id: String, invited: Bool?) {
        let date = Self.date(event), eventID = event["event_id"] as? String
        rooms[id]?.joined = date
        rooms[id]?.joinEvent = eventID
        rooms[id]?.wasInvited = invited
        guard let eventID, let date else { return }
        times[eventID] = date
        // With nothing before it, it is the join every time.
        guard let invited, let member = members[id], member != eventID || Self.replaced(event) != nil else { return }
        joins[member] = .init(event: eventID, date: date, wasInvited: invited)
    }

    private mutating func set(_ join: Join, room id: String) {
        rooms[id]?.joined = join.date
        rooms[id]?.joinEvent = join.event
        rooms[id]?.wasInvited = join.wasInvited
        times[join.event] = join.date
    }

    /// Whether an invitation came before this member event. Nil: something did, but not said what.
    public static func wasInvited(_ event: [String: Any]) -> Bool? {
        if let before = membershipBefore(event) { return before == "invite" }
        return replaced(event) == nil ? false : nil
    }

    private static func membershipBefore(_ event: [String: Any]) -> String? {
        ((event["unsigned"] as? [String: Any])?["prev_content"] as? [String: Any])?["membership"] as? String
    }

    /// The member event before this one, when I was in the room already: this one is a new name
    /// or picture.
    private static func memberBefore(_ event: [String: Any]) -> String? {
        membershipBefore(event) == "join" ? replaced(event) : nil
    }

    private static func replaced(_ event: [String: Any]) -> String? {
        (event["unsigned"] as? [String: Any])?["replaces_state"] as? String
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
                var receipt = ChatNews.Receipt(scope, eventID: eventID, time: time)
                if time == nil {
                    // What was written after it was sent is new all the same (hub#257).
                    receipt.sent = sent[eventID]
                    // For a thread it mostly does not matter when its event was: `missing` says where it does.
                    if case .thread = scope {} else { needs.append(.time(room: id, event: eventID)) }
                }
                rooms[id]?.receipts.append(receipt)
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
            guard let known else { continue }
            rooms[id]?.receipts[index].time = known
            rooms[id]?.receipts[index].sent = nil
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
        case "m.push_rules": highlights = (content?["global"] as? [String: Any]).map(ChatHighlightRules.init)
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
        if isDeleted { deleted[id, default: []].insert(eventID) }
        if place(of: eventID, in: room) != nil {
            if isDeleted { delete(eventID, in: id) }
            return
        }
        if event["type"] as? String == "m.room.redaction", let target = content["redacts"] as? String ?? event["redacts"] as? String {
            deleted[id, default: []].insert(target)
            delete(target, in: id)
        }

        let relation = content["m.relates_to"] as? [String: Any], target = relation?["event_id"] as? String
        // Deleted before it was seen here, and the server no longer says where it stood: in the room
        // it would read what is above it when it is mine, and a receipt on a thread's is refused.
        if isDeleted, known == nil, relation == nil { return }
        var root = known, isAbout = false
        switch relation?["rel_type"] as? String {
        case "m.thread": root = target
        case "m.annotation", "m.replace":
            isAbout = true
            if relation?["rel_type"] as? String == "m.replace", !isDeleted, let target, edits[target].map({ $0.date <= date }) ?? true {
                edits[target] = .init(room: id, event: eventID, date: date)
            }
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
                                 isDeleted: isDeleted, mentionsMe: isMessage && sender != account.userID && mentionsMe(content), isToAll: isToAll(content))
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

    /// "@alle", and my name is not beside it.
    private func isToAll(_ content: [String: Any]) -> Bool {
        let mentions = content["m.mentions"] as? [String: Any]
        return mentions?["room"] as? Bool == true && (mentions?["user_ids"] as? [String])?.contains(account.userID) != true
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
    /// No mention at all is sure to be there.
    private var isOff = false
    private var rooms: Set<String> = []
    private var roots: Set<String> = []

    /// `rules`: the `global` part of `m.push_rules`.
    public init(_ rules: [String: Any]) {
        for rule in rules["override"] as? [[String: Any]] ?? [] {
            let id = rule["rule_id"] as? String ?? "", isOn = rule["enabled"] as? Bool ?? true
            if id.hasPrefix(".") {
                if id == ".m.rule.master" ? isOn : id == ".m.rule.is_user_mention" && !isOn { isOff = true }
            } else if isOn, !Self.highlights(rule) {
                add(rule["conditions"] as? [[String: Any]] ?? [])
            }
        }
    }

    private static func highlights(_ rule: [String: Any]) -> Bool {
        (rule["actions"] as? [Any] ?? []).contains { action in
            guard let tweak = action as? [String: Any], tweak["set_tweak"] as? String == "highlight" else { return false }
            return tweak["value"] as? Bool ?? true
        }
    }

    private mutating func add(_ conditions: [[String: Any]]) {
        func pattern(_ key: String) -> String? {
            conditions.first { $0["kind"] as? String == "event_match" && $0["key"] as? String == key }?["pattern"] as? String
        }
        // "Neue Artikel": the article's own post, never a reply.
        if conditions.contains(where: { ($0["key"] as? String)?.hasPrefix(#"content.de\.iphoneblog\.article"#) == true }) { return }
        if let root = pattern(#"content.m\.relates_to.event_id"#), root.hasPrefix("$") {
            roots.insert(root)
        } else if let room = pattern("room_id"), room.hasPrefix("!") {
            rooms.insert(room)
        } else {
            isOff = true
        }
    }

    /// Whether a mention in this thread, or in the room itself (`root` nil), is on that list.
    public func reach(room: String, root: String?) -> Bool { !isOff && !rooms.contains(room) && root.map { !roots.contains($0) } ?? true }
}
