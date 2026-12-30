import Foundation

/// Stumm, Normal and Folgen as push rules, the hidden list and `de.iphoneblog.steps` (contract
/// version 3, hub docs/read-state.md from "Steps: what the builders found" on). Pure: it reads the
/// account's rules as `GET /pushrules/` gives them and says what to send, in which order.
/// NotificationPrefs sends it.
///
/// Today's rules and the hidden list stay the truth, because app 1.1 and the web chat read and
/// write them; `de.iphoneblog.steps` says only what they cannot: which silent room rules are
/// Stumm (`rooms`), and which threads were let back in from a muted room (`lifted`).
enum StepRules {
    enum Step: String, Equatable, Sendable { case stumm, normal, folgen }

    /// Each kind's rules, in the server's order (the first one wins).
    typealias Rules = [String: [[String: Any]]]

    static func alle(_ room: String) -> String { "de.iphoneblog.alle.\(room)" }
    static func alleThreads(_ room: String) -> String { "de.iphoneblog.alle_threads.\(room)" }
    static let threadPrefix = "de.iphoneblog.thread."
    static func thread(_ room: String, _ root: String) -> String { "\(threadPrefix)\(room).\(root)" }
    static func lifted(_ room: String, _ root: String) -> String { "\(liftedPrefix)\(room).\(root)" }
    static func liftedMe(_ room: String, _ root: String) -> String { "\(liftedMePrefix)\(room).\(root)" }
    static func key(_ room: String, _ root: String) -> String { "\(room)|\(root)" }

    // MARK: `de.iphoneblog.steps`

    struct StepsData: Equatable {
        static let type = "de.iphoneblog.steps"
        /// Rooms on Stumm: their silent room rule means Stumm, not Element's "Mentions and keywords".
        var rooms: Set<String> = []
        /// Threads let back in from a room on Stumm (`roomID|rootEventID`). Only THAT they were:
        /// their step is the rule and the hidden list, as for any thread (C111).
        var lifted: Set<String> = []
        /// After the way back: no client converts or repairs while it is there.
        var back: Int?
        /// Keys this version does not know, kept as they were.
        var unknown: [String: AnyHashableJSON] = [:]

        init(rooms: Set<String> = [], lifted: Set<String> = [], back: Int? = nil) {
            self.rooms = rooms
            self.lifted = lifted
            self.back = back
        }

        init(_ object: [String: Any]) {
            rooms = Set(((object["rooms"] as? [String: Any]) ?? [:]).filter { ($0.value as? String) == "stumm" }.keys)
            lifted = Set(((object["lifted"] as? [Any]) ?? []).compactMap { $0 as? String })
            back = object["back"] as? Int
            for (key, value) in object where !["v", "rooms", "lifted", "back"].contains(key) {
                unknown[key] = AnyHashableJSON(value)
            }
        }

        var body: Data {
            var out: [String: Any] = unknown.mapValues(\.value)
            out["v"] = 1
            if let back {
                out["back"] = back
            } else {
                out["rooms"] = Dictionary(uniqueKeysWithValues: rooms.map { ($0, "stumm") })
                out["lifted"] = lifted.sorted()
            }
            return (try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])) ?? Data(#"{"v":1}"#.utf8)
        }
    }

    // MARK: Reading (contract 3: the first line that fits)

    static func room(_ room: String, rules: Rules, steps: StepsData) -> Step {
        if list(rules, "override").contains(where: { id($0) == room && !notifies($0) }) { return .stumm }
        if let rule = list(rules, "room").first(where: { id($0) == room }), !notifies(rule) {
            return steps.rooms.contains(room) ? .stumm : .normal
        }
        if list(rules, "underride").contains(where: { id($0) == alle(room) }) { return .folgen }
        if list(rules, "room").contains(where: { id($0) == room && notifies($0) }) { return .folgen }
        return .normal
    }

    /// A thread's step and whether it is Stumm only through its room. Hidden and notifications
    /// on together is Stumm (C104).
    static func thread(room: String, root: String, roomStep: Step, hidden: Set<String>, rules: Rules,
                       steps: StepsData) -> (step: Step, throughRoom: Bool) {
        let key = Self.key(room, root)
        if roomStep == .stumm, !steps.lifted.contains(key) { return (.stumm, true) }
        if hidden.contains(key) { return (.stumm, false) }
        if followed(room, root, rules: rules) { return (.folgen, false) }
        return (.normal, false)
    }

    static func followed(_ room: String, _ root: String, rules: Rules) -> Bool {
        list(rules, "underride").contains { id($0) == thread(room, root) && notifies($0) }
    }

    /// The room has a silent room rule (Stumm, Element's, or the Blog room's own): a thread that
    /// is to ring there needs the two overrides.
    static func silencedByRoomRule(_ room: String, rules: Rules) -> Bool {
        list(rules, "room").contains { id($0) == room && !notifies($0) }
    }

    /// The Blog room's own silence: its `room` rule, where the account has neither that nor the room
    /// off. This one request and no other: the SDK's `setRoomNotificationMode` deletes every rule that
    /// names the room, so a discussion followed on the web was followed no more once the app came
    /// (ios#567).
    static func silenceBlog(_ blog: String, rules: Rules) -> Request? {
        if (rules["room"] ?? []).contains(where: { id($0) == blog }) { return nil }
        if list(rules, "override").contains(where: { id($0) == blog && !notifies($0) }) { return nil }
        return .put(kind: "override", id: blog, body: silent, after: nil)
    }

    // MARK: Writing (contract 2: new before old)

    enum Request: Equatable {
        case put(kind: String, id: String, body: String, after: String?)
        case delete(kind: String, id: String)

        /// The path under `/_matrix/client/v3/pushrules/global/`, with its query.
        var path: String {
            switch self {
            case .put(let kind, let id, _, let after):
                let base = "\(kind)/\(MatrixREST.segment(id))"
                return after.map { "\(base)?after=\(MatrixREST.segment($0))" } ?? base
            case .delete(let kind, let id):
                return "\(kind)/\(MatrixREST.segment(id))"
            }
        }
    }

    /// One change: rule requests, the steps entry and the hidden list, in the order to
    /// send. `stepsFirst`: the entry goes before the rules (it adds), else after them (it takes
    /// away), so a cut leaves a state that reads right or is cleaned up (C105).
    struct Change: Equatable {
        var requests: [Request] = []
        var steps: StepsData?
        var stepsFirst = false
        /// true: into `hidden_threads`, false: out of it, nil: as it is. The pin that goes with
        /// Stumm is ChatSteps.choose's, not this.
        var hidden: Bool?
        /// The thread `hidden` is for.
        var threadKey: String?
    }

    static func writeRoom(_ room: String, to step: Step, rules: Rules, steps: StepsData, me: String) -> Change {
        var change = Change()
        var data = steps
        data.back = nil
        func drop(_ kind: String, _ ruleID: String) {
            if list(rules, kind).contains(where: { id($0) == ruleID }) { change.requests.append(.delete(kind: kind, id: ruleID)) }
        }
        /// The room's entries in `lifted` and every pair of overrides in it.
        func dropLifted() {
            data.lifted = data.lifted.filter { !$0.hasPrefix(room + "|") }
            for ruleID in overrideIDs(of: room, rules: rules) { drop("override", ruleID) }
        }
        switch step {
        case .stumm:
            data.rooms.insert(room)
            change.stepsFirst = true
            change.requests.append(.put(kind: "room", id: room, body: silent, after: nil))
            drop("underride", alle(room)); drop("underride", alleThreads(room)); drop("override", room)
            // Set to Stumm again: nothing is let back in.
            dropLifted()
        case .normal:
            drop("underride", alle(room)); drop("underride", alleThreads(room)); drop("override", room)
            if steps.rooms.contains(room) {
                drop("room", room)
                dropLifted()
            } else {
                // Element's silent rule stays, and with it the overrides of followed threads.
                data.lifted = data.lifted.filter { !$0.hasPrefix(room + "|") }
            }
            data.rooms.remove(room)
        case .folgen:
            change.requests.append(.put(kind: "underride", id: alleThreads(room), body: alleThreadsBody(room),
                                        after: lowestThreadRule(room, rules: rules)))
            change.requests.append(.put(kind: "underride", id: alle(room), body: alleBody(room), after: alleThreads(room)))
            drop("room", room); drop("override", room)
            dropLifted()
            data.rooms.remove(room)
        }
        change.steps = data == steps ? nil : data
        return change
    }

    /// Stumm in a conversation of two (hub#234): above the server's own rules, so being named there
    /// is silent too. Folgen has no rule: the server's own one for rooms of two rings.
    static func isMutedConversation(_ room: String, rules: Rules) -> Bool {
        list(rules, "override").contains { id($0) == room && !notifies($0) }
    }

    static func writeConversation(_ room: String, muted: Bool, rules: Rules) -> Change {
        guard muted != isMutedConversation(room, rules: rules) else { return Change() }
        let body: [String: Any] = ["conditions": [["kind": "event_match", "key": "room_id", "pattern": room]], "actions": [Any]()]
        guard muted, let data = try? JSONSerialization.data(withJSONObject: body, options: [.sortedKeys, .withoutEscapingSlashes]) else {
            return Change(requests: [.delete(kind: "override", id: room)])
        }
        return Change(requests: [.put(kind: "override", id: room, body: String(decoding: data, as: UTF8.self), after: nil)])
    }

    static func writeThread(room: String, root: String, to step: Step, roomStep: Step, rules: Rules,
                            steps: StepsData, me: String, mentionsOn: Bool) -> Change {
        let key = Self.key(room, root)
        var change = Change(threadKey: key)
        var data = steps
        data.back = nil
        let has = { (kind: String, ruleID: String) in list(rules, kind).contains { id($0) == ruleID } }
        func dropOverrides() {
            if has("override", liftedMe(room, root)) { change.requests.append(.delete(kind: "override", id: liftedMe(room, root))) }
            if has("override", lifted(room, root)) { change.requests.append(.delete(kind: "override", id: lifted(room, root))) }
        }
        func putOverrides() {
            // The thread rule first, the mention rule on top of it (mute-server-probe.md, "Addition 2").
            change.requests.append(.put(kind: "override", id: lifted(room, root), body: liftedBody(room, root), after: nil))
            // Only while "Erwähnungen und Antworten" is on (C108).
            if mentionsOn {
                change.requests.append(.put(kind: "override", id: liftedMe(room, root), body: liftedMeBody(room, root, me: me), after: nil))
            } else if has("override", liftedMe(room, root)) {
                change.requests.append(.delete(kind: "override", id: liftedMe(room, root)))
            }
        }
        let dropRule = { if has("underride", thread(room, root)) { change.requests.append(.delete(kind: "underride", id: thread(room, root))) } }
        if roomStep == .stumm {
            switch step {
            case .stumm:
                // Back to what the room says; its own rule stays for the day the room is not muted.
                dropOverrides()
                data.lifted.remove(key)
            case .normal:
                data.lifted.insert(key)
                change.stepsFirst = true
                dropRule()
                dropOverrides()
                change.hidden = false
            case .folgen:
                data.lifted.insert(key)
                change.stepsFirst = true
                change.requests.append(.put(kind: "underride", id: thread(room, root), body: threadBody(room, root), after: nil))
                putOverrides()
                change.hidden = false
            }
        } else {
            switch step {
            case .stumm:
                change.hidden = true
                dropRule()
                dropOverrides()
            case .normal:
                dropRule()
                dropOverrides()
                change.hidden = false
            case .folgen:
                change.requests.append(.put(kind: "underride", id: thread(room, root), body: threadBody(room, root), after: nil))
                if silencedByRoomRule(room, rules: rules) { putOverrides() }
                change.hidden = false
            }
        }
        change.steps = data == steps ? nil : data
        return change
    }

    // MARK: Every start (contract 4.2)

    /// What older versions may have written since: an "Aus" override (removal 1), a hidden thread
    /// with notifications on (removal 2), `alle` alone or in the wrong order. All of it can be done
    /// again; nothing else old is removed. Nothing after the way back.
    static func repairs(oneRooms: [String], rules: Rules, hidden: Set<String>, steps: StepsData, me: String,
                        mentionsOn: Bool) -> Change {
        var change = Change()
        guard steps.back == nil else { return change }
        var data = steps
        for room in oneRooms.sorted() {
            if list(rules, "override").contains(where: { id($0) == room && !notifies($0) }) {
                data.rooms.insert(room)
                change.stepsFirst = true
                if !list(rules, "room").contains(where: { id($0) == room && !notifies($0) }) {
                    change.requests.append(.put(kind: "room", id: room, body: silent, after: nil))
                }
                change.requests.append(.delete(kind: "override", id: room))
            }
            change.requests += repairOrder(room, rules: rules)
        }
        for rule in list(rules, "underride") {
            guard let ruleID = id(rule), ruleID.hasPrefix(threadPrefix), notifies(rule),
                  let key = threadKey(of: rule), hidden.contains(key) else { continue }
            change.requests.append(.delete(kind: "underride", id: ruleID))
        }
        // A lifted thread hidden since (the web chat, 1.1) is Stumm by itself: it leaves `lifted`.
        data.lifted.subtract(hidden)
        change.requests += overrideRepairs(rules: rules, hidden: hidden, steps: data, me: me, mentionsOn: mentionsOn)
        change.steps = data == steps ? nil : data
        return change
    }

    /// The two overrides match each thread's step (contract 4.2): there when the thread is on
    /// Folgen and its room has a silent `room` rule, and it is lifted or the room is not on Stumm;
    /// `lifted_me` only while "Erwähnungen und Antworten" is on. Else both go.
    static func overrideRepairs(rules: Rules, hidden: Set<String>, steps: StepsData, me: String, mentionsOn: Bool) -> [Request] {
        var wanted: [String: (room: String, root: String)] = [:]
        for rule in list(rules, "underride") where notifies(rule) {
            guard let ruleID = id(rule), ruleID.hasPrefix(threadPrefix), let key = threadKey(of: rule),
                  !hidden.contains(key) else { continue }
            let (room, root) = split(key)
            guard silencedByRoomRule(room, rules: rules) else { continue }
            let roomOnStumm = steps.rooms.contains(room)
            guard steps.lifted.contains(key) || !roomOnStumm else { continue }
            wanted[key] = (room, root)
        }
        let present = Set(list(rules, "override").compactMap(id))
        var requests: [Request] = []
        for (_, thread) in wanted.sorted(by: { $0.key < $1.key }) {
            let one = lifted(thread.room, thread.root), mine = liftedMe(thread.room, thread.root)
            if !present.contains(one) {
                requests.append(.put(kind: "override", id: one, body: liftedBody(thread.room, thread.root), after: nil))
            }
            if mentionsOn, !present.contains(mine) || !present.contains(one) {
                // On top of the thread's own override, so put again when that one is new.
                requests.append(.put(kind: "override", id: mine, body: liftedMeBody(thread.room, thread.root, me: me), after: nil))
            }
            if !mentionsOn, present.contains(mine) { requests.append(.delete(kind: "override", id: mine)) }
        }
        let keep = Set(wanted.values.flatMap { [lifted($0.room, $0.root), liftedMe($0.room, $0.root)] })
        for ruleID in present.sorted() where (ruleID.hasPrefix(liftedPrefix) || ruleID.hasPrefix(liftedMePrefix)) && !keep.contains(ruleID) {
            requests.append(.delete(kind: "override", id: ruleID))
        }
        return requests
    }

    static let liftedPrefix = "de.iphoneblog.lifted."
    static let liftedMePrefix = "de.iphoneblog.lifted_me."

    /// The ids of the room's overrides for lifted and followed threads.
    static func overrideIDs(of room: String, rules: Rules) -> [String] {
        list(rules, "override").compactMap(id).filter { $0.hasPrefix(liftedPrefix + room + ".") || $0.hasPrefix(liftedMePrefix + room + ".") }
    }

    static func split(_ key: String) -> (String, String) {
        let parts = key.split(separator: "|", maxSplits: 1).map(String.init)
        return (parts.first ?? "", parts.count > 1 ? parts[1] : "")
    }

    /// An entry in `rooms` whose room rule is gone (an older version set the room to something
    /// else) goes at the next fresh read (C105); the caller skips this while a write of its own is open.
    static func staleRooms(rules: Rules, steps: StepsData) -> Set<String> {
        steps.rooms.filter { room in !list(rules, "room").contains { id($0) == room && !notifies($0) } }
    }

    /// Its threads' own rules, then alle_threads, then alle. `alle` alone (an older version) or
    /// any other order gives the requests that put it right; none when it is right.
    static func repairOrder(_ room: String, rules: Rules) -> [Request] {
        let ids = list(rules, "underride").compactMap(id)
        guard let alleAt = ids.firstIndex(of: alle(room)) else { return [] }
        let threadsAt = ids.firstIndex(of: alleThreads(room))
        let lastThread = ids.lastIndex { $0.hasPrefix("\(threadPrefix)\(room).") }
        let right = threadsAt.map { at in at < alleAt && (lastThread.map { $0 < at } ?? true) } ?? false
        guard !right else { return [] }
        return [.put(kind: "underride", id: alleThreads(room), body: alleThreadsBody(room), after: lowestThreadRule(room, rules: rules)),
                .put(kind: "underride", id: alle(room), body: alleBody(room), after: alleThreads(room))]
    }

    static func lowestThreadRule(_ room: String, rules: Rules) -> String? {
        list(rules, "underride").compactMap(id).last { $0.hasPrefix("\(threadPrefix)\(room).") }
    }

    // MARK: Bodies

    /// A `room` rule that says nothing; mentions come before it and still ring.
    static let silent = #"{"actions":[]}"#
    static let ring: [Any] = ["notify", ["set_tweak": "sound", "value": "default"]]

    static func alleBody(_ room: String) -> String {
        json(["conditions": [match("room_id", room), match("type", "m.room.message")], "actions": ring])
    }

    static func alleThreadsBody(_ room: String) -> String {
        json(["conditions": [match("room_id", room), match("content.m\\.relates_to.rel_type", "m.thread")], "actions": [String]()])
    }

    static func threadConditions(_ room: String, _ root: String) -> [[String: Any]] {
        [match("room_id", room), match("content.m\\.relates_to.rel_type", "m.thread"), match("content.m\\.relates_to.event_id", root)]
    }

    static func threadBody(_ room: String, _ root: String) -> String {
        json(["conditions": threadConditions(room, root), "actions": ring])
    }

    static func liftedBody(_ room: String, _ root: String) -> String {
        json(["conditions": threadConditions(room, root), "actions": ring])
    }

    static func liftedMeBody(_ room: String, _ root: String, me: String) -> String {
        let mention: [String: Any] = ["kind": "event_property_contains", "key": "content.m\\.mentions.user_ids", "value": me]
        return json(["conditions": threadConditions(room, root) + [mention], "actions": ring + [["set_tweak": "highlight"]]])
    }

    private static func match(_ key: String, _ pattern: String) -> [String: Any] {
        ["kind": "event_match", "key": key, "pattern": pattern]
    }

    // MARK: Helpers

    static func list(_ rules: Rules, _ kind: String) -> [[String: Any]] {
        (rules[kind] ?? []).filter { ($0["enabled"] as? Bool) ?? true }
    }

    static func id(_ rule: [String: Any]) -> String? { rule["rule_id"] as? String }

    static func notifies(_ rule: [String: Any]) -> Bool {
        ((rule["actions"] as? [Any]) ?? []).contains { ($0 as? String) == "notify" }
    }

    /// `roomID|rootEventID` of a thread rule, read from its conditions.
    static func threadKey(of rule: [String: Any]) -> String? {
        var pattern: [String: String] = [:]
        for condition in (rule["conditions"] as? [[String: Any]]) ?? [] where condition["kind"] as? String == "event_match" {
            if let key = condition["key"] as? String, let value = condition["pattern"] as? String { pattern[key] = value }
        }
        guard let room = pattern["room_id"], let root = pattern["content.m\\.relates_to.event_id"] else { return nil }
        return key(room, root)
    }

    /// The rules of `GET /pushrules/`'s `global`, the kinds that are there.
    static func rules(fromGlobal global: [String: Any]) -> Rules {
        var out: Rules = [:]
        for kind in ["override", "content", "room", "sender", "underride"] {
            if let list = global[kind] as? [[String: Any]] { out[kind] = list }
        }
        return out
    }

    static func json(_ object: Any) -> String {
        (try? JSONSerialization.data(withJSONObject: object, options: [.sortedKeys])).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
    }
}

/// A JSON value kept as it was read, so unknown keys go back unchanged.
struct AnyHashableJSON: Equatable {
    let value: Any
    init(_ value: Any) { self.value = value }
    static func == (a: Self, b: Self) -> Bool { StepRules.json(["v": a.value]) == StepRules.json(["v": b.value]) }
}
