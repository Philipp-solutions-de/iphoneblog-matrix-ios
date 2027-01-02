import Foundation

/// The backup and the way back (contract version 2, section 4). Pure: NotificationPrefs reads,
/// sends and writes. Every start's conversions are `StepRules.repairs`.
enum StepsMigration {
    /// `de.iphoneblog.steps_backup`: the account's own push rules, whole and in the server's
    /// order, and the hidden threads, from before the first change. Written once, before anything
    /// else changes; if that fails, nothing changes. Never overwritten.
    struct Backup: Equatable {
        static let type = "de.iphoneblog.steps_backup"
        var ts: Int
        var build: String
        var rules: StepRules.Rules
        /// `de.iphoneblog.hidden_threads` as it was, kept whole.
        var hidden: AnyHashableJSON

        init(ts: Int, build: String, rules: StepRules.Rules, hidden: Any) {
            self.ts = ts
            self.build = build
            self.rules = StepsMigration.own(rules)
            self.hidden = AnyHashableJSON(hidden)
        }

        init?(_ object: [String: Any]) {
            guard (object["v"] as? Int) == 1, let ts = object["ts"] as? Int, let rules = object["rules"] as? [String: Any] else { return nil }
            self.ts = ts
            build = object["build"] as? String ?? ""
            self.rules = StepRules.rules(fromGlobal: rules)
            hidden = AnyHashableJSON(object["hidden"] ?? [String: Any]())
        }

        var body: Data {
            let out: [String: Any] = ["v": 1, "ts": ts, "build": build, "rules": rules, "hidden": hidden.value]
            return (try? JSONSerialization.data(withJSONObject: out, options: [.sortedKeys])) ?? Data()
        }

        static func == (a: Backup, b: Backup) -> Bool {
            a.ts == b.ts && a.build == b.build && a.hidden == b.hidden && StepRules.json(a.rules) == StepRules.json(b.rules)
        }
    }

    /// The account's own rules: the server's defaults (their IDs start with ".") left out.
    static func own(_ rules: StepRules.Rules) -> StepRules.Rules {
        rules.mapValues { $0.filter { !(StepRules.id($0)?.hasPrefix(".") ?? true) } }
    }

    // MARK: The way back (contract 4.3)

    /// For every #one room and the Blog room, the backup's rules in their order; the thread
    /// rules removal 2 took away; then `alle_threads`, every `lifted` and `lifted_me`, and the
    /// rules of ours for these rooms that are not in the backup go. Thread steps chosen since stay,
    /// in the forms older versions read. The caller writes `steps` as `{"v":1,"back":…}` first
    /// (C98), so no client converts or repairs while these requests run; a PUT whose `after=` rule
    /// is not there any more goes again without the parameter.
    static func wayBack(backup: StepRules.Rules, now: StepRules.Rules, rooms: [String]) -> [StepRules.Request] {
        let roomSet = Set(rooms)
        func forRooms(_ id: String) -> Bool {
            roomSet.contains(id) || rooms.contains { id == StepRules.alle($0) }
        }
        func ours(_ id: String) -> Bool {
            id.hasPrefix("de.iphoneblog.alle_threads.") || id.hasPrefix("de.iphoneblog.lifted.") || id.hasPrefix("de.iphoneblog.lifted_me.")
        }
        let present = { (kind: String, id: String) in StepRules.list(now, kind).contains { StepRules.id($0) == id } }
        var out: [StepRules.Request] = []
        for kind in ["override", "room", "underride"] {
            let all = (backup[kind] ?? []).compactMap(StepRules.id)
            for rule in backup[kind] ?? [] {
                guard let id = StepRules.id(rule) else { continue }
                // Thread rules removal 2 took away come back; one still there stays as it is.
                let thread = kind == "underride" && id.hasPrefix(StepRules.threadPrefix)
                guard forRooms(id) || (thread && !present(kind, id)) else { continue }
                let index = all.firstIndex(of: id) ?? 0
                out.append(.put(kind: kind, id: id, body: body(of: rule), after: index > 0 ? all[index - 1] : nil))
            }
            let saved = Set(all)
            for rule in now[kind] ?? [] {
                guard let id = StepRules.id(rule), !saved.contains(id), ours(id) || forRooms(id) else { continue }
                out.append(.delete(kind: kind, id: id))
            }
        }
        return out
    }

    /// A rule's body for a PUT: its conditions, pattern and actions.
    static func body(of rule: [String: Any]) -> String {
        var body: [String: Any] = ["actions": rule["actions"] ?? []]
        if let conditions = rule["conditions"] { body["conditions"] = conditions }
        if let pattern = rule["pattern"] { body["pattern"] = pattern }
        return StepRules.json(body)
    }
}
