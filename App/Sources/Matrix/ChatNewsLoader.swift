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

    private let userID: String
    private let store: ChatNewsStore
    private let api: API
    private let status: (Error) -> Int?
    private let clock: () -> Date
    private let threadFlags: (_ roomID: String, _ content: [String: Any]) -> Void
    /// An answer brought the account's hint (ReadHint).
    var hintAnswered: ((_ content: [String: Any]) -> Void)?
    /// An answer brought the account's list of blocked people. Told before the marks show.
    var blockedAnswered: ((Set<String>) -> Void)?
    /// A room or thread opened and not all it needs could be asked for (`want`).
    var leftOpen: () -> Void = { }
    /// Told before a request the reader asked for by a tap: it goes out though the app's own requests
    /// wait after a failure (`RequestPause`).
    var isTapped: (_ method: String, _ path: String) -> Void = { _, _ in }

    private var feed: ChatNewsFeed
    private var position: String?
    /// What the answers left open, in order; what failed waits here for the next time.
    private var open: [ChatNewsFeed.Need] = []
    /// Rooms loaded far enough to say what is new.
    private var answered: Set<String> = []
    private var isRunning = false, again = false, stopped = false
    private var hasFailed = false
    /// `ChatNewsStore.timesBehind` when the last answer was asked for.
    private var asked = 0
    /// What the reader's tap asks for, until its turn comes; then the next request is the tap's.
    private var tapped: ChatNewsFeed.Need?, isNextTapped = false
    /// Where the joins found are kept (`ChatNewsFeed.Join`).
    private let defaults: UserDefaults?
    private static let joinsPrefix = "chatkit.joins"
    private var keptJoins: [String: ChatNewsFeed.Join] = [:]
    private var joinsKey: String { "\(Self.joinsPrefix).\(userID)" }

    /// Something could not be asked: worth another try later.
    var isIncomplete: Bool { !open.isEmpty || position == nil || hasFailed }

    init(userID: String, store: ChatNewsStore, api: @escaping API, status: @escaping (Error) -> Int?,
         clock: @escaping () -> Date = Date.init, defaults: UserDefaults? = nil,
         threadFlags: @escaping (_ roomID: String, _ content: [String: Any]) -> Void) {
        self.userID = userID
        self.store = store
        self.api = api
        self.status = status
        self.clock = clock
        self.threadFlags = threadFlags
        self.defaults = defaults
        let joins = defaults?.data(forKey: "\(Self.joinsPrefix).\(userID)").flatMap { try? JSONDecoder().decode([String: ChatNewsFeed.Join].self, from: $0) }
        feed = ChatNewsFeed(userID: userID, joins: joins ?? [:])
    }

    /// Sign-out: every account's.
    static func forgetJoins(in defaults: UserDefaults = .standard) {
        for key in defaults.dictionaryRepresentation().keys where key.hasPrefix(joinsPrefix) { defaults.removeObject(forKey: key) }
    }

    private func keepJoins() {
        guard let defaults, !stopped else { return }
        let joins = feed.joinsInUse
        guard joins != keptJoins, let data = try? JSONEncoder().encode(joins) else { return }
        keptJoins = joins
        defaults.set(data, forKey: joinsKey)
    }

    /// Asks for what came since. Asked meanwhile, it goes once more afterwards, never twice at a time.
    /// False when it left the asking to one already running.
    @discardableResult
    func refresh() async -> Bool {
        guard !stopped else { return false }
        if isRunning { again = true; return false }
        isRunning = true
        repeat {
            again = false
            await load()
        } while again && !stopped
        isRunning = false
        return true
    }

    /// A room or thread is about to open: its new posts come first.
    func want(_ place: ChatNewsStore.Place) async {
        guard !stopped, let need = feed.want(room: place.roomID, root: place.root) else { return }
        open.insert(need, at: 0)
        guard !isRunning else { return }
        isRunning = true
        await work()
        isRunning = false
        if again { await refresh() }
        if isIncomplete, !stopped { leftOpen() }
    }

    /// The reader taps "Zum ersten Neuen" (ios#626): what is missing is asked for now, also when that
    /// failed before and the next try is planned for later. Never two requests at a time: while one
    /// runs, this waits for its turn. Back once there is an answer, or none.
    func askAgain(_ place: ChatNewsStore.Place) async {
        guard !stopped else { return }
        // Nothing is known of the room itself yet.
        guard feed.rooms[place.roomID] != nil else {
            if !isRunning { isNextTapped = true }
            await refresh()
            return await wait { !isRunning }
        }
        guard let need = feed.want(room: place.roomID, root: place.root, again: true) else { return }
        open.removeAll { $0 == need }
        open.insert(need, at: 0)
        tapped = need
        await wait { !isRunning || !open.contains(need) }
        // Here by now, or what ran before it failed and it had no turn.
        guard !isRunning, open.contains(need), !stopped else { return }
        isRunning = true
        await work()
        isRunning = false
        if again { await refresh() }
        if isIncomplete, !stopped { leftOpen() }
    }

    private func wait(until isDone: () -> Bool) async {
        while !stopped, !Task.isCancelled, !isDone() { try? await Task.sleep(for: .milliseconds(100)) }
    }

    func stop() { stopped = true }

    private func load() async {
        let asked = store.timesBehind
        let answer = await sync()
        hasFailed = answer == nil
        guard !stopped else { return }
        guard let answer else { return store.isCurrent([]) }
        self.asked = asked
        let needs = feed.sync(answer)
        ChatDeletedReplies.heard(feed.deleted)
        open.removeAll { ChatNewsFeed.replaces(needs, $0) }
        for need in needs where !open.contains(need) { open.append(need) }
        handOverFlags(answer)
        await settleStartLine()
        guard feed.account.readBase != nil else { return }
        await work()
    }

    /// Asks for what is open, one after the other, then for what that leaves undecided. The first
    /// load shows each room once it is decided; later ones keep what is known until they are through.
    private func work() async {
        let isFirst = answered.isEmpty
        while !stopped {
            if open.isEmpty { open = feed.missing() }
            if isFirst, !decided.subtracting(answered).isEmpty { show() }
            guard let need = open.first, let more = await fetch(need) else { break }
            ChatDeletedReplies.heard(feed.deleted)
            open.removeAll { $0 == need }
            for need in more where !open.contains(need) { open.append(need) }
        }
        if !stopped { show() }
        keepJoins()
    }

    private var decided: Set<String> { Set(feed.rooms.keys).subtracting(open.map(\.room)).subtracting(feed.unanswered) }

    private func show() {
        answered.formUnion(decided)
        // An answer from before the app was away says nothing about what came since.
        store.show(feed, rooms: answered, current: hasFailed || asked != store.timesBehind ? [] : decided)
    }

    // MARK: Asking

    /// Its own connection to the server, apart from the SDK's, with neither of the parts that hand
    /// a message out only once (to_device, e2ee).
    private static let path = "/_matrix/client/unstable/org.matrix.simplified_msc3575/sync?timeout=0&set_presence=offline"

    private func sync() async -> [String: Any]? {
        let body: [String: Any] = [
            "conn_id": "news",
            "lists": ["all": ["ranges": [[0, 199]], "timeline_limit": 20, "required_state": [["m.room.member", "$ME"]]]],
            "extensions": ["receipts": ["enabled": true], "account_data": ["enabled": true]],
        ]
        do {
            let answer = try await call("POST", Self.path + (position.map { "&pos=" + Self.query($0) } ?? ""), body)
            position = answer["pos"] as? String
            return answer
        } catch {
            // The server forgot the position: from the start, once. What is known stays.
            guard position != nil, status(error) == 400 else { return nil }
            position = nil
            return await sync()
        }
    }

    /// Deletions too: one in a gap takes away a post known before it.
    private static let postsOnly = query(#"{"types":["# + (ChatNewsFeed.messageTypes.sorted() + ["m.room.redaction"]).map { "\"\($0)\"" }.joined(separator: ",") + "]}")

    /// A member event with what was before it. Synapse leaves that out of /event, and out of the room's
    /// state; the filter keeps the room's other members out.
    static func memberPath(room: String, event: String) -> String {
        "/_matrix/client/v3/rooms/\(segment(room))/context/\(segment(event))?limit=0&filter=" + query(#"{"lazy_load_members":true,"types":["m.room.member"]}"#)
    }

    /// What more it needs; nil when the server could not be asked.
    private func fetch(_ need: ChatNewsFeed.Need) async -> [ChatNewsFeed.Need]? {
        if need == tapped { (tapped, isNextTapped) = (nil, true) }
        let room = "/rooms/" + Self.segment(need.room)
        func from(_ token: String?) -> String { token.map { "&from=" + Self.query($0) } ?? "" }
        do {
            switch need {
            case .older(let id, let token):
                return feed.older(try await call("GET", "/_matrix/client/v3\(room)/messages?dir=b&limit=50&filter=\(Self.postsOnly)" + from(token)), room: id)
            case .threads(let id, let token):
                return feed.threads(try await call("GET", "/_matrix/client/v1\(room)/threads?include=all&limit=50" + from(token)), room: id)
            case .replies(let id, let root, let token):
                let path = "/_matrix/client/v1\(room)/relations/\(Self.segment(root))/m.thread?dir=b&limit=50" + from(token)
                return feed.replies(try await call("GET", path), room: id, root: root)
            case .mentions(let token):
                return feed.mentions(try await call("GET", "/_matrix/client/v3/notifications?only=highlight&limit=50" + from(token)))
            case .time(_, let event):
                let ts = try await call("GET", "/_matrix/client/v3\(room)/event/\(Self.segment(event))")["origin_server_ts"] as? NSNumber
                feed.time(ts.map { Date(timeIntervalSince1970: $0.doubleValue / 1000) }, of: event)
                return []
            case .joined(let id, let event):
                guard let event = try await call("GET", Self.memberPath(room: id, event: event))["event"] as? [String: Any] else {
                    feed.refused(need)
                    return []
                }
                return feed.joined(event, room: id)
            }
        } catch {
            // Refused for good, or gone: nothing more will come. Anything else is asked again.
            guard let status = status(error), [400, 403, 404].contains(status) else { return nil }
            feed.refused(need)
            return []
        }
    }

    private func settleStartLine() async {
        guard feed.account.readBase == nil else { return }
        let path = "/_matrix/client/v3/user/\(Self.segment(userID))/account_data/de.iphoneblog.read_base"
        let base = await ChatReadBase.settle(newestEvent: feed.newestEvent, clock: clock(), load: {
            do { return try await call("GET", path) } catch where status(error) == 404 { return nil }
        }, save: { _ = try await call("PUT", path, $0) })
        if let base { feed.setReadBase(base) }
    }

    private func handOverFlags(_ answer: [String: Any]) {
        let data = (answer["extensions"] as? [String: Any])?["account_data"] as? [String: Any]
        for item in data?["global"] as? [[String: Any]] ?? [] where item["type"] as? String == "de.iphoneblog.read_hint" {
            hintAnswered?(item["content"] as? [String: Any] ?? [:])
        }
        if (data?["global"] as? [[String: Any]])?.contains(where: { $0["type"] as? String == "m.ignored_user_list" }) == true {
            blockedAnswered?(feed.account.ignored)
        }
        for (room, items) in data?["rooms"] as? [String: [[String: Any]]] ?? [:] {
            for item in items where item["type"] as? String == "de.iphoneblog.marked_unread_threads" {
                threadFlags(room, item["content"] as? [String: Any] ?? [:])
            }
        }
    }

    private func call(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> [String: Any] {
        if isNextTapped { isNextTapped = false; isTapped(method, path) }
        let data = try await api(method, path, body.map { try JSONSerialization.data(withJSONObject: $0) })
        return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
    private static func segment(_ text: String) -> String { text.addingPercentEncoding(withAllowedCharacters: unreserved) ?? text }
    private static func query(_ text: String) -> String { segment(text) }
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
    private let pause: Duration
    private let places: @MainActor () -> [ChatNewsStore.Place]
    private let look: @MainActor (ChatNewsStore.Place) async -> Void
    private var inFront = false
    private var looking: Task<Void, Never>?

    init(every pause: Duration = .seconds(3), places: @escaping @MainActor () -> [ChatNewsStore.Place],
         look: @escaping @MainActor (ChatNewsStore.Place) async -> Void) {
        self.pause = pause
        self.places = places
        self.look = look
    }

    func dotsChanged() { start() }

    /// Behind, no new look starts; one under way ends with its place.
    func setInFront(_ inFront: Bool) {
        self.inFront = inFront
        if inFront { start() }
    }

    private func start() {
        guard looking == nil, inFront, !places().isEmpty else { return }
        looking = Task { [weak self] in
            while let self, inFront, case let shown = places(), !shown.isEmpty {
                for place in shown where inFront { await look(place) }
                try? await Task.sleep(for: pause)
            }
            self?.looking = nil
        }
    }
}
