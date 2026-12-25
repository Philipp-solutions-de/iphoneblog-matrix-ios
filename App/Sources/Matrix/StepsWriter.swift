import Foundation
import os

/// The steps' server side, one place for the order that protects an account (contract 4.1):
/// nothing changes before `de.iphoneblog.steps_backup` is on the server, a backup there is never
/// overwritten, and a read that fails with anything but 404 writes nothing. StepsModel calls it;
/// StepsWriterTests run it against a fake server.
///
/// Two devices at once: each reads the rules BEFORE it asks whether a backup is there, and no
/// device changes a rule before its own backup PUT has been answered. So a device that finds no
/// backup read its rules before any device changed one, and the backup it writes holds the old
/// settings, even when it lands after the other device's (both hold the same rules then).
@MainActor
final class StepsWriter {
    /// One call to the server: method, path, body. Throws the call's error; a refused call carries
    /// its status (MatrixREST.status(of:)).
    typealias API = (_ method: String, _ path: String, _ body: Data?) async throws -> Data

    struct Hidden {
        /// Into the list or out of it; true when the server took it.
        var set: (_ hidden: Bool, _ roomID: String, _ root: String) async -> Bool
    }

    enum AccountRead {
        case missing, unknown
        case present([String: Any])
    }

    static let hiddenType = "de.iphoneblog.hidden_threads"

    private let log = Logger(subsystem: "de.iphoneblog.app", category: "steps")
    private let api: API
    private let userID: String
    private let hidden: Hidden
    private let build: String
    private let now: () -> Date
    /// The backup is on the server (read or written by this device).
    private(set) var backupThere = false

    init(api: @escaping API, userID: String, hidden: Hidden, build: String, now: @escaping () -> Date = Date.init) {
        self.api = api
        self.userID = userID
        self.hidden = hidden
        self.build = build
        self.now = now
    }

    // MARK: Reading

    /// The account's push rules; nil without an answer.
    func fetchRules() async -> StepRules.Rules? {
        guard let data = try? await api("GET", "/_matrix/client/v3/pushrules/", nil),
              let global = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["global"] as? [String: Any] else { return nil }
        return StepRules.rules(fromGlobal: global)
    }

    /// An account data entry. Only the server's "not found" counts as missing (PushDefaults).
    func accountData(_ type: String) async -> AccountRead {
        do {
            let data = try await api("GET", path(type), nil)
            guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return .unknown }
            return .present(object)
        } catch where MatrixREST.status(of: error) == 404 {
            return .missing
        } catch {
            return .unknown
        }
    }

    /// The rules, then the entry, as the server holds them now; nil when either is not answered.
    func readFresh() async -> (rules: StepRules.Rules, steps: StepRules.StepsData)? {
        guard let rules = await fetchRules() else { return nil }
        switch await accountData(StepRules.StepsData.type) {
        case .present(let object): return (rules, StepRules.StepsData(object))
        case .missing: return (rules, StepRules.StepsData())
        case .unknown: return nil
        }
    }

    /// Whether a backup is on the server; asked once a read found one.
    func lookForBackup() async {
        if !backupThere, case .present = await accountData(StepsMigration.Backup.type) { backupThere = true }
    }

    // MARK: The backup

    /// The backup before anything else changes. `rules` must have been read before this call:
    /// see the type's note on two devices. False: nothing may be written.
    func ensureBackup(rules: StepRules.Rules) async -> Bool {
        if backupThere { return true }
        switch await accountData(StepsMigration.Backup.type) {
        case .present:
            backupThere = true
            return true
        case .unknown:
            log.error("steps: the backup could not be read; nothing changes")
            return false
        case .missing:
            // The hidden list as the server holds it: only its 404 is an empty list. Not read, no
            // backup, and no change until the next start (a backup is never written again).
            let stored: Any
            switch await accountData(Self.hiddenType) {
            case .present(let object): stored = object
            case .missing: stored = [String: Any]()
            case .unknown:
                log.error("steps: the hidden list could not be read for the backup; nothing changes")
                return false
            }
            let backup = StepsMigration.Backup(ts: Int(now().timeIntervalSince1970 * 1000), build: build, rules: rules,
                                               hidden: stored)
            do {
                _ = try await api("PUT", path(StepsMigration.Backup.type), backup.body)
            } catch {
                log.error("steps: the backup could not be written; nothing changes")
                return false
            }
            backupThere = true
            log.notice("steps: backup written")
            return true
        }
    }

    // MARK: Writing

    /// One change, after the backup: an entry that adds goes first, one that takes away last.
    /// Answers the entry as it stands on the server afterwards; nil when a write failed (or the
    /// backup is not there), with what was sent before it left as it is.
    func apply(_ change: StepRules.Change, rules: StepRules.Rules, steps: StepRules.StepsData) async -> StepRules.StepsData? {
        guard await ensureBackup(rules: rules) else { return nil }
        var data = steps
        if change.stepsFirst, let next = change.steps {
            guard await writeSteps(next) else { return nil }
            data = next
        }
        if change.hidden == true, case let (room, root)? = change.threadKey.map(StepRules.split) {
            guard await hidden.set(true, room, root) else { return nil }
        }
        for request in change.requests {
            guard await send(request) else { return nil }
        }
        if change.hidden == false, case let (room, root)? = change.threadKey.map(StepRules.split) {
            guard await hidden.set(false, room, root) else { return nil }
        }
        if !change.stepsFirst, let next = change.steps {
            guard await writeSteps(next) else { return nil }
            data = next
        }
        return data
    }

    /// The entry alone (C105's clean-up), after the backup.
    func writeSteps(_ steps: StepRules.StepsData, rules: StepRules.Rules) async -> Bool {
        guard await ensureBackup(rules: rules) else { return false }
        return await writeSteps(steps)
    }

    private func writeSteps(_ steps: StepRules.StepsData) async -> Bool {
        (try? await api("PUT", path(StepRules.StepsData.type), steps.body)) != nil
    }

    func send(_ request: StepRules.Request) async -> Bool {
        let base = "/_matrix/client/v3/pushrules/global/"
        switch request {
        case .put(let kind, let id, let body, let after):
            if (try? await api("PUT", base + request.path, Data(body.utf8))) != nil { return true }
            // An `after=` rule that is not there any more: on top instead; the next read repairs the order.
            guard after != nil else { return false }
            return (try? await api("PUT", base + StepRules.Request.put(kind: kind, id: id, body: body, after: nil).path,
                                   Data(body.utf8))) != nil
        case .delete:
            do {
                _ = try await api("DELETE", base + request.path, nil)
                return true
            } catch {
                return MatrixREST.status(of: error) == 404
            }
        }
    }

    // MARK: The way back

    /// `steps` becomes `{"v":1,"back":…}` first (C98), then the backup's rules go back. False when
    /// the backup or the rules cannot be read, or a request failed (it can be done again).
    func wayBack(rooms: [String]) async -> Bool {
        guard case .present(let object) = await accountData(StepsMigration.Backup.type),
              let backup = StepsMigration.Backup(object), let rules = await fetchRules() else { return false }
        guard await writeSteps(StepRules.StepsData(back: Int(now().timeIntervalSince1970 * 1000))) else { return false }
        var failed = 0
        for request in StepsMigration.wayBack(backup: backup.rules, now: rules, rooms: rooms) {
            if !(await send(request)) { failed += 1 }
        }
        if failed > 0 { log.error("steps: the way back left \(failed, privacy: .public) rules; it can be done again") }
        return failed == 0
    }

    private func path(_ type: String) -> String {
        "/_matrix/client/v3/user/\(MatrixREST.segment(userID))/account_data/\(type)"
    }
}
