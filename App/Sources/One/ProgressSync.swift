import Foundation
import OSLog
import UIKit

/// Carries PlaybackProgress to the account's progress service on the homeserver, so the web
/// chat and another device resume at the same place (infra ADR-0001, §3 and §7).
///
/// - `GET /_iphoneblog/v1/progress?since=<ms>` on launch, on opening #one and on coming back to
///   the foreground; what is newer than this device's copy wins.
/// - `PUT /_iphoneblog/v1/progress` with every pending key, at most 200 a request: every 15 s
///   while playing, and at once on pause, seek, the end, closing the page and going to the
///   background.
/// - `DELETE /_iphoneblog/v1/progress` for "Wiedergabeverlauf löschen".
///
/// Signed out it does nothing and progress stays on the device. Any failure keeps the local
/// copy and its pending keys and tries again later, with a growing pause; a 404 (the service is
/// not there yet) pauses ten minutes. Playback never waits for it.
///
/// Places and a waiting deletion go out only for the account they belong to (ios#594).
@MainActor
final class ProgressSync {
    struct Account {
        /// The homeserver's base URL, as the client knows it.
        let base: URL
        let token: String
        /// The Matrix user, to keep `since` per account.
        let user: String
        /// A fresh token for this account, never another's: its places must not go to whoever
        /// signs in next.
        var refresh: TokenRetry.Refresh = { _ in .refused }
    }

    static let shared = ProgressSync(progress: .shared)
    nonisolated static let path = "/_iphoneblog/v1/progress"
    /// While playing, one PUT at most this often.
    static let interval: TimeInterval = 15
    /// The service takes at most this many entries a request.
    static let batch = 200

    /// The signed-in account, read at each call so a refreshed token counts; nil signed out.
    var account: @MainActor () async -> Account? = { nil }

    private let progress: PlaybackProgress
    private let session: URLSession
    private let defaults: UserDefaults
    private let now: () -> Date
    private var lastPush: Date = .distantPast
    private var lastPull: Date = .distantPast
    /// No request before this, after a failure.
    private var pausedUntil: Date = .distantPast
    private var failures = 0
    private var running = false
    /// Work asked for and not yet done: a trigger while a request runs adds its own here, and
    /// the running chain does it once afterwards.
    private var wantPull = false
    private var wantPush = false
    /// Callers whose work was queued behind a running chain; resumed when the chain ends.
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var observers: [NSObjectProtocol] = []
    /// How often the history was deleted (`send`).
    private var deletions = 0
    private var backgroundTask = UIBackgroundTaskIdentifier.invalid
    private let log = Logger(subsystem: Brand.bundleID, category: "progress")
    private static let sinceKey = "one.playback.since"
    /// The accounts whose deletion waits for the service.
    private static let deleteKey = "one.playback.deleteFor"
    /// Before ios#594: one marker for the device. Nobody knows whose it is, so it is dropped.
    private static let oldDeleteKey = "one.playback.deleteAll"

    init(progress: PlaybackProgress, session: URLSession = .shared, defaults: UserDefaults = .standard,
         now: @escaping () -> Date = Date.init, observeApp: Bool = true) {
        self.progress = progress
        self.session = session
        self.defaults = defaults
        self.now = now
        defaults.removeObject(forKey: Self.oldDeleteKey)
        progress.flushHook = { [weak self] urgent in self?.changed(urgent: urgent) }
        guard observeApp else { return }
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.enterBackground() }
        })
        observers.append(center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { Task { await self?.sync() } }
        })
    }

    // MARK: - Triggers

    /// A place changed. Urgent (pause, seek, end, close): send now; else at most every 15 s.
    func changed(urgent: Bool) {
        guard urgent || now().timeIntervalSince(lastPush) >= Self.interval else { return }
        Task { await push() }
    }

    /// Launch, opening #one, the foreground: fetch what is newer, then send what is pending.
    func sync(force: Bool = true) async {
        guard force || now().timeIntervalSince(lastPull) >= 10 else { return }
        wantPull = true
        wantPush = true
        await drain()
    }

    func push() async {
        wantPush = true
        await drain()
    }

    /// "Wiedergabeverlauf löschen". The device forgets at once; the service when it answers.
    /// True when the service confirmed it, false when it waits for the next sync.
    func deleteAll() async -> Bool {
        let account = await self.account()
        if let account { progress.use(account.user) }
        progress.clearSynced()
        deletions += 1
        if let owner = progress.owner { waitingDeletions.insert(owner) }
        clearSince()
        pausedUntil = .distantPast
        guard let account else { return false }
        do {
            try await sendDeleteIfPending(account)
            return true
        } catch {
            log.info("progress delete waits: \(String(describing: error), privacy: .public)")
            return false
        }
    }

    private func enterBackground() {
        endBackgroundTask()
        // A token's refresh can outlast iOS' time: give it back then, or iOS ends the app.
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "progress") { [weak self] in
            MainActor.assumeIsolated { self?.endBackgroundTask() }
        }
        Task {
            await push()
            endBackgroundTask()
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }

    // MARK: - Requests

    enum Failure: Error, Equatable {
        case status(Int)
        case body
        /// The history was deleted while the request waited for its token.
        case deleted
        /// Another account signed in while the request was out.
        case accountChanged
    }

    /// One request chain at a time. A trigger while one runs has queued its own work (wantPull,
    /// wantPush) and waits here; the chain does that work once, then lets every waiter go, so a
    /// background task ends only after its PUT went out.
    private func drain() async {
        if running {
            await withCheckedContinuation { waiters.append($0) }
            return
        }
        running = true
        defer {
            running = false
            let done = waiters
            waiters = []
            done.forEach { $0.resume() }
        }
        while wantPull || wantPush {
            // Paused after a failure, or signed out: the work stays queued for the next trigger.
            guard now() >= pausedUntil, let account = await account() else { return }
            progress.use(account.user)
            let pull = wantPull, push = wantPush
            wantPull = false
            wantPush = false
            do {
                try await sendDeleteIfPending(account)
                try checkOwner(account)
                if pull { try await self.pull(account) }
                if push { try await pushPending(account) }
                failures = 0
            } catch Failure.accountChanged {
                // Nothing failed: once more, for the account that is here now.
                wantPull = wantPull || pull
                wantPush = wantPush || push
            } catch {
                // What failed stays queued; pending keys stay pending in PlaybackProgress anyway.
                wantPull = wantPull || pull
                wantPush = wantPush || push
                failures += 1
                let pause: TimeInterval
                if case Failure.status(404) = error { pause = 600 } else { pause = min(600, Self.interval * pow(2, Double(failures - 1))) }
                pausedUntil = now().addingTimeInterval(pause)
                log.info("progress sync failed, next try in \(Int(pause)) s: \(String(describing: error), privacy: .public)")
                return
            }
        }
    }

    private func sendDeleteIfPending(_ account: Account) async throws {
        guard waitingDeletions.contains(account.user) else { return }
        var request = Self.request(account, method: "DELETE")
        request.timeoutInterval = 20
        let (_, status) = try await send(request, account)
        guard (200..<300).contains(status) else { throw Failure.status(status) }
        waitingDeletions.remove(account.user)
    }

    private var waitingDeletions: Set<String> {
        get { Set(defaults.stringArray(forKey: Self.deleteKey) ?? []) }
        set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.deleteKey) }
            else { defaults.set(newValue.sorted(), forKey: Self.deleteKey) }
        }
    }

    /// The places here are still this account's.
    private func checkOwner(_ account: Account) throws {
        guard progress.owner == account.user else { throw Failure.accountChanged }
    }

    private func pull(_ account: Account) async throws {
        var request = Self.request(account, method: "GET", since: since(account))
        request.timeoutInterval = 20
        let (data, status) = try await send(request, account)
        lastPull = now()
        if status == 304 { return }
        guard status == 200 else { throw Failure.status(status) }
        guard let answer = try? JSONDecoder().decode(ProgressWire.Answer.self, from: data) else { throw Failure.body }
        progress.merge(answer.items.mapValues(\.entry))
        if let serverNow = answer.now { setSince(serverNow, account) }
    }

    private func pushPending(_ account: Account) async throws {
        let all = progress.pendingEntries()
        guard !all.isEmpty else { return }
        lastPush = now()
        let keys = all.keys.sorted()
        for start in stride(from: 0, to: keys.count, by: Self.batch) {
            let slice = Dictionary(uniqueKeysWithValues: keys[start..<min(start + Self.batch, keys.count)].map { ($0, all[$0]!) })
            // An entry the service would refuse (over 6 h, no time) stays on the device only.
            let items = slice.compactMapValues(ProgressWire.Item.init)
            let refused = slice.filter { items[$0.key] == nil }
            if !refused.isEmpty { progress.markSent(refused) }
            guard !items.isEmpty else { continue }
            var request = Self.request(account, method: "PUT")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONEncoder().encode(ProgressWire.Body(items: items))
            request.timeoutInterval = 30
            let (data, status) = try await send(request, account)
            if status == 400 {
                // Our body is wrong; sending it again cannot help. The device keeps the places.
                log.error("progress PUT refused (400); \(slice.count) entries stay local")
                progress.markSent(slice)
                continue
            }
            guard status == 200 else { throw Failure.status(status) }
            progress.markSent(slice)
            // The entries as stored: another device's newer place wins here too.
            if let answer = try? JSONDecoder().decode(ProgressWire.Answer.self, from: data) {
                progress.merge(answer.items.mapValues(\.entry))
            }
        }
    }

    /// One request; an expired token gets one fresh one. No answer to the refresh throws as a lost
    /// connection, so what was to go up stays pending. Places deleted meanwhile do not go up again.
    private func send(_ request: URLRequest, _ account: Account) async throws -> (Data, Int) {
        let before = deletions
        let answer = try await TokenRetry.send(token: account.token, refresh: account.refresh, status: { $0.1 }) { token in
            guard deletions == before || request.httpMethod == "DELETE" else { throw Failure.deleted }
            var request = request
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
        // A deletion is done for the account that asked for it, whoever is here now.
        if request.httpMethod != "DELETE" { try checkOwner(account) }
        return answer
    }

    nonisolated static func request(_ account: Account, method: String, since: Int64? = nil) -> URLRequest {
        var components = URLComponents(url: account.base, resolvingAgainstBaseURL: false) ?? URLComponents()
        components.path = components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")).isEmpty
            ? path : "/" + components.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path
        if let since { components.queryItems = [URLQueryItem(name: "since", value: String(since))] }
        var request = URLRequest(url: components.url ?? account.base)
        request.httpMethod = method
        request.setValue("Bearer \(account.token)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData
        return request
    }

    // MARK: - since, per account

    private func since(_ account: Account) -> Int64? {
        (defaults.dictionary(forKey: Self.sinceKey)?[account.user] as? NSNumber)?.int64Value
    }

    private func setSince(_ value: Int64, _ account: Account) {
        defaults.set([account.user: NSNumber(value: value)], forKey: Self.sinceKey)
    }

    private func clearSince() { defaults.removeObject(forKey: Self.sinceKey) }
}

/// The service's JSON (ADR-0001 §3): `pos` and `dur` in seconds, `done`, `at` in ms.
enum ProgressWire {
    struct Item: Codable, Equatable {
        let pos: Double
        let dur: Double
        let done: Bool
        let at: Int64

        /// Nil when the service would refuse it: no length, over 6 h, or no time.
        init?(_ entry: PlaybackProgress.Entry) {
            guard let at = entry.at, entry.duration > 0, entry.duration <= 6 * 3600, entry.position.isFinite else { return nil }
            dur = entry.duration
            pos = min(max(0, entry.position), entry.duration)
            done = entry.finished
            self.at = Int64(at)
        }

        var entry: PlaybackProgress.Entry {
            PlaybackProgress.Entry(position: done ? 0 : pos, duration: dur, finished: done, at: Double(at))
        }
    }

    struct Body: Encodable {
        let items: [String: Item]
    }

    struct Answer: Decodable {
        let items: [String: Item]
        let now: Int64?
    }
}

extension ChatSession {
    /// The account the progress service knows: the homeserver the client talks to, its current
    /// access token (refreshed by the SDK) and the Matrix user.
    func progressAccount() -> ProgressSync.Account? {
        guard let base = URL(string: client.homeserver()), let token = try? client.session().accessToken else { return nil }
        return ProgressSync.Account(base: base, token: token, user: userID, refresh: tokenRefresh)
    }
}
