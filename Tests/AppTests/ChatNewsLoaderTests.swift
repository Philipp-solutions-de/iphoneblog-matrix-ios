import IBChatKit
import XCTest
#if canImport(iphoneblog)
@testable import iphoneblog
#endif

/// Fetching what the marks need (ios#551): one request at a time, only when asked, and no answer
/// for a room before everything it needs is there. The server is a table here.
@MainActor
final class ChatNewsLoaderTests: XCTestCase {
    private let me = "@me:x", anna = "@anna:x", room = "!a:x"

    @MainActor
    private final class Server {
        struct Refusal: Error { let status: Int }
        /// "POST sync", "threads", "replies", "messages", "event", "context", "GET read_base", "PUT read_base" → answers in turn; the last one stays.
        var answers: [String: [Result<[String: Any], Error>]] = [:]
        var log: [String] = []
        var bodies: [[String: Any]] = []
        var paths: [String] = []
        var gate: CheckedContinuation<Void, Never>?
        var holds = false
        /// A room with a long history, for "messages": paged and filtered as the server does it.
        var timeline: Timeline?

        static func name(_ method: String, _ path: String) -> String {
            if path.contains("simplified_msc3575") { return "POST sync" }
            if path.contains("read_base") { return method + " read_base" }
            if path.contains("/threads?") { return "threads" }
            if path.contains("/relations/") { return "replies" }
            if path.contains("/messages?") { return "messages" }
            if path.contains("/event/") { return "event" }
            if path.contains("/context/") { return "context" }
            return method + " " + path
        }

        func api(_ method: String, _ path: String, _ body: Data?) async throws -> Data {
            let name = Self.name(method, path)
            log.append(name)
            paths.append(path)
            if let body, let json = try JSONSerialization.jsonObject(with: body) as? [String: Any] { bodies.append(json) }
            if holds { await withCheckedContinuation { gate = $0 } }
            if name == "messages", let timeline { return try JSONSerialization.data(withJSONObject: timeline.page(path)) }
            guard var list = answers[name], !list.isEmpty else { throw Refusal(status: 404) }
            let answer = list.count > 1 ? list.removeFirst() : list[0]
            answers[name] = list
            return try JSONSerialization.data(withJSONObject: try answer.get())
        }
    }

    /// Oldest first; a page's token is the number of events before it.
    private struct Timeline {
        let events: [[String: Any]]

        func page(_ path: String) -> [String: Any] {
            let query = URLComponents(string: path)?.queryItems ?? []
            func value(_ name: String) -> String? { query.first { $0.name == name }?.value }
            var end = value("from").flatMap(Int.init) ?? events.count
            let filter = value("filter").flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
            let types = filter?["types"] as? [String]
            var chunk: [[String: Any]] = []
            while end > 0, chunk.count < value("limit").flatMap(Int.init) ?? 10 {
                end -= 1
                if types?.contains(events[end]["type"] as? String ?? "") != false { chunk.append(events[end]) }
            }
            return end == 0 ? ["chunk": chunk] : ["chunk": chunk, "end": "\(end)"]
        }
    }

    private let server = Server()
    private var store = ChatNewsStore(around: .init())
    private var flags: [String: [String]] = [:]
    private var dots: [ChatNewsStore.Place] = []

    private func loader(_ defaults: UserDefaults? = nil) -> ChatNewsLoader {
        ChatNewsLoader(userID: me, store: store, api: { [server] in try await server.api($0, $1, $2) },
                       status: { ($0 as? Server.Refusal)?.status }, clock: { Date(timeIntervalSince1970: 999) }, defaults: defaults,
                       threadFlags: { [unowned self] room, content in flags[room] = content["roots"] as? [String] })
    }

    private func event(_ n: Int, in root: Int? = nil) -> [String: Any] {
        var content: [String: Any] = ["body": "x"]
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
        return ["event_id": "$\(n)", "sender": anna, "type": "m.room.message", "origin_server_ts": n * 1000, "content": content]
    }

    private func sync(_ events: [[String: Any]], pos: String, initial: Bool = true, receipt: (event: Int, thread: String)? = nil,
                      base: Int? = nil, flagged: [String]? = nil) -> [String: Any] {
        var value: [String: Any] = ["timeline": events]
        if initial {
            value["initial"] = true
            value["required_state"] = [["event_id": "$0", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": 0,
                                        "content": ["membership": "join"]]]
        }
        var extensions: [String: Any] = [:]
        if let receipt {
            extensions["receipts"] = ["rooms": [room: ["content": ["$\(receipt.event)": ["m.read": [me: ["ts": 50_000, "thread_id": receipt.thread]]]]]]]
        }
        extensions["account_data"] = [
            "global": base.map { [["type": "de.iphoneblog.read_base", "content": ["ts": $0 * 1000]]] } ?? [],
            "rooms": flagged.map { [room: [["type": "de.iphoneblog.marked_unread_threads", "content": ["roots": $0]]]] } ?? [:],
        ]
        return ["pos": pos, "rooms": events.isEmpty && !initial ? [:] : [room: value], "extensions": extensions]
    }

    private func threads(_ list: [(root: Int, latest: Int)]) -> [String: Any] {
        ["chunk": list.map { item in
            event(item.root).merging(["unsigned": ["m.relations": ["m.thread": ["count": 1, "latest_event": event(item.latest, in: item.root)]]]]) { $1 }
        }]
    }

    func testTheFirstLoadSettlesTheStartLineBeforeTheThreads() async {
        server.answers = ["POST sync": [.success(sync([event(10), event(40)], pos: "1"))], "threads": [.success(threads([(10, 20)]))],
                          "PUT read_base": [.success([:])]]
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(server.log, ["POST sync", "GET read_base", "PUT read_base", "threads"])
        XCTAssertEqual(server.bodies.last?["ts"] as? Int, 40_000, "the newest event's time, not this device's clock")
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), ChatNews.Mark.none, "a reply from before the start line")
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 2)
        XCTAssertTrue((server.paths.first ?? "").contains("timeout=0"), "it asks once and hangs on to nothing")
        XCTAssertFalse((server.paths.first ?? "").contains("pos="))
        XCTAssertTrue((server.paths.first ?? "").contains("set_presence=offline") || server.bodies.first?["set_presence"] as? String == "offline")
        let extensions = server.bodies.first?["extensions"] as? [String: Any]
        XCTAssertEqual(Set(extensions?.keys.map { $0 } ?? []), ["receipts", "account_data"], "nothing that would take a message from the SDK's own sync")
        XCTAssertNotEqual(server.bodies.first?["conn_id"] as? String, "room-list")
    }

    /// "Nothing new" from before the app was away counts again only with an answer (ios#630), and not
    /// with one that was asked for before.
    func testNothingNewCountsOnlyWithAnAnswerSinceTheAppWasAway() async {
        let read = (event: 10, thread: "main")
        server.answers = ["POST sync": [.success(sync([event(10)], pos: "1", receipt: read, base: 1)), .failure(Server.Refusal(status: 502)),
                                        .success(sync([], pos: "2", initial: false))], "threads": [.success(threads([]))]]
        store = ChatNewsStore(around: .init(readUpTo: { _, _ in (Date(timeIntervalSince1970: 10), nil) }))
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(store.sureOpening(roomID: room, root: nil), .end)
        store.isBehind = true
        XCTAssertNil(store.sureOpening(roomID: room, root: nil), "away")
        let asked = store.timesBehind
        await loader.refresh()
        XCTAssertTrue(store.caughtUp(asked: asked))
        XCTAssertNil(store.sureOpening(roomID: room, root: nil), "asked in vain")
        XCTAssertEqual(store.opening(roomID: room, root: nil), .end)

        server.holds = true
        let running = Task { await loader.refresh() }
        while server.gate == nil { await Task.yield() }
        store.isBehind = true
        server.holds = false
        server.gate?.resume()
        _ = await running.value
        XCTAssertNil(store.sureOpening(roomID: room, root: nil), "asked for before it was away again")
        await loader.refresh()
        XCTAssertEqual(store.sureOpening(roomID: room, root: nil), .end)
    }

    /// Deleted elsewhere while its thread was closed: the SDK can keep the text, so the thread shows
    /// what this sync says (ios#577).
    func testAReplyDeletedElsewhereIsRemembered() async {
        let gone = "$\(UUID().uuidString)"
        let redaction: [String: Any] = ["event_id": "$41", "sender": anna, "type": "m.room.redaction", "origin_server_ts": 41_000,
                                        "content": ["redacts": gone]]
        server.answers = ["POST sync": [.success(sync([event(10), event(40)], pos: "1", base: 5)), .success(sync([redaction], pos: "2", initial: false))],
                          "threads": [.success(threads([]))]]
        let loader = loader()
        await loader.refresh()
        XCTAssertFalse(ChatDeletedReplies.contains(gone))
        await loader.refresh()
        XCTAssertTrue(ChatDeletedReplies.contains(gone))
        // Its thread opens only now, and what loads for it changes nothing.
        server.answers["replies"] = [.success(["chunk": [event(20, in: 10)]])]
        await loader.want(.init(roomID: room, root: "$10"))
        await loader.refresh()
        XCTAssertTrue(ChatDeletedReplies.contains(gone))
        XCTAssertFalse(ChatDeletedReplies.contains("$10") || ChatDeletedReplies.contains("$20"))
    }

    /// The big rooms hold a few posts among hundreds of joins, invitations and power levels.
    func testOneNewPostBeforeManyJoinsIsFound() async {
        func join(_ n: Int) -> [String: Any] {
            ["event_id": "$\(n)", "sender": "@p\(n):x", "type": "m.room.member", "state_key": "@p\(n):x", "origin_server_ts": n * 1000,
             "content": ["membership": "join"]]
        }
        let all = [event(10), event(11)] + (12...1211).map(join)
        server.timeline = .init(events: all)
        var first = sync(Array(all.suffix(20)), pos: "1", receipt: (10, "main"), base: 5)
        var rooms = first["rooms"] as? [String: [String: Any]] ?? [:]
        rooms[room]?["limited"] = true
        rooms[room]?["prev_batch"] = "\(all.count - 20)"
        first["rooms"] = rooms
        server.answers = ["POST sync": [.success(first)], "threads": [.success(threads([]))], "event": [.success(event(10))]]
        await loader().refresh()
        XCTAssertEqual(store.mark(roomID: room), .dot)
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 1)
        XCTAssertLessThanOrEqual(server.log.count { $0 == "messages" }, 2, "posts are asked for, not every join")
    }

    /// ios#599: a new name before more posts than are loaded first. Two requests, and at the next start none.
    func testANewNameIsLookedIntoOnce() async throws {
        let suite = "joins-\(UUID().uuidString)", defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        func member(_ n: Int, before: String? = nil, replaces: Int) -> [String: Any] {
            var unsigned: [String: Any] = ["replaces_state": "$\(replaces)"]
            if let before { unsigned["prev_content"] = ["membership": before] }
            return ["event_id": "$\(n)", "sender": me, "type": "m.room.member", "state_key": me, "origin_server_ts": n * 1000,
                    "content": ["membership": "join"], "unsigned": unsigned]
        }
        server.timeline = .init(events: [event(20), event(60), event(100), event(110)])
        var first = sync([event(100), event(110)], pos: "1", base: 5)
        first["rooms"] = [room: ["timeline": [event(100), event(110)], "initial": true, "limited": true, "prev_batch": "2",
                                 "required_state": [member(90, replaces: 30)]] as [String: Any]]
        server.answers = ["POST sync": [.success(first)], "threads": [.success(threads([]))],
                          "context": [.success(["event": member(90, before: "join", replaces: 30)]), .success(["event": member(30, before: "invite", replaces: 10)])]]
        await loader(defaults).refresh()
        XCTAssertEqual(server.log.count { $0 == "context" }, 2)
        XCTAssertTrue(server.paths.contains { $0.contains("/context/%2490?limit=0&filter=") }, "\(server.paths)")
        XCTAssertEqual(store.rooms[room]?.joined, Date(timeIntervalSince1970: 30))

        server.log = []
        await loader(defaults).refresh()
        XCTAssertEqual(server.log.count { $0 == "context" }, 0, "\(server.log)")
        XCTAssertEqual(store.rooms[room]?.joined, Date(timeIntervalSince1970: 30))

        ChatNewsLoader.forgetJoins(in: defaults)
        XCTAssertFalse(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("chatkit.joins") }, "signed out: nothing stays")
    }

    func testAPageWithoutAPostIsNotTheEnd() async {
        var first = sync([event(40)], pos: "1", receipt: (10, "main"), base: 5)
        first["rooms"] = [room: (first["rooms"] as? [String: [String: Any]] ?? [:])[room]!.merging(["limited": true, "prev_batch": "a"]) { $1 }]
        server.answers = ["POST sync": [.success(first)], "threads": [.success(threads([]))], "event": [.success(event(10))],
                          "messages": [.success(["chunk": [[String: Any]](), "end": "b"]), .success(["chunk": [event(20), event(10)]])]]
        await loader().refresh()
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 2)
    }

    /// ios#626: who taps "Zum ersten Neuen" after a request failed, asks for the older posts again. A
    /// direct message is a room like any other here.
    func testARoomWantedAgainAfterAFailureAsksAgain() async {
        var first = sync([event(40)], pos: "1", receipt: (10, "main"), base: 5)
        first["rooms"] = [room: (first["rooms"] as? [String: [String: Any]] ?? [:])[room]!.merging(["limited": true, "prev_batch": "a"]) { $1 }]
        server.answers = ["POST sync": [.success(first)], "threads": [.success(threads([]))], "event": [.success(event(10))],
                          "messages": [.failure(URLError(.networkConnectionLost))]]
        await assertAsksAgain("messages", root: nil, then: ["chunk": [event(20), event(10)]])
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 2)
    }

    /// The same in a thread, for its replies.
    func testAThreadWantedAgainAfterAFailureAsksAgain() async {
        let latest: [String: Any] = ["m.relations": ["m.thread": ["count": 3, "latest_event": event(40, in: 10)]]]
        server.answers = ["POST sync": [.success(sync([event(10)], pos: "1", base: 5))],
                          "threads": [.success(["chunk": [event(10).merging(["unsigned": latest]) { $1 }]])],
                          "replies": [.failure(URLError(.networkConnectionLost))]]
        await assertAsksAgain("replies", root: "$10", then: ["chunk": [event(40, in: 10), event(30, in: 10), event(20, in: 10)]])
        XCTAssertEqual(store.newCount(roomID: room, root: "$10"), 3)
    }

    private func assertAsksAgain(_ request: String, root: String?, then answer: [String: Any], line: UInt = #line) async {
        let loader = loader(), place = ChatNewsStore.Place(roomID: room, root: root)
        func asked() -> Int { server.log.count { $0 == request } }
        await loader.refresh()
        await loader.want(place)
        let before = asked()
        XCTAssertGreaterThan(before, 0, "void: it was not asked for", line: line)
        var tapped: [String] = []
        loader.isTapped = { tapped.append($0 + " " + $1) }
        await loader.want(place)
        XCTAssertEqual(asked(), before, "the screen itself asks once", line: line)
        await loader.askAgain(place)
        XCTAssertEqual(asked(), before + 1, "a tap asks nothing", line: line)
        XCTAssertEqual(tapped.count, 1, "the app's own pause would hold the tap's request back, or others go through with it", line: line)
        XCTAssertTrue(tapped.first?.contains(root == nil ? "/messages?" : "/m.thread?") == true, "\(tapped)", line: line)
        server.answers[request] = [.success(answer)]
        await loader.askAgain(place)
        XCTAssertEqual(asked(), before + 2, "a tap after the server is back asks nothing", line: line)
        await loader.askAgain(place)
        XCTAssertEqual(asked(), before + 2, "all is there: nothing more to ask", line: line)
    }

    /// Taps while a request runs wait for it: one at a time, and what they asked for comes with it.
    func testTapsDuringARequestSendNoSecondOne() async {
        var first = sync([event(40)], pos: "1", receipt: (10, "main"), base: 5)
        first["rooms"] = [room: (first["rooms"] as? [String: [String: Any]] ?? [:])[room]!.merging(["limited": true, "prev_batch": "a"]) { $1 }]
        server.answers = ["POST sync": [.success(first)], "threads": [.success(threads([]))], "event": [.success(event(10))],
                          "messages": [.failure(URLError(.networkConnectionLost)), .success(["chunk": [event(20), event(10)]])]]
        let loader = loader(), place = ChatNewsStore.Place(roomID: room, root: nil)
        await loader.refresh()
        let before = server.log.count
        server.holds = true
        server.gate = nil
        let taps = (1...3).map { _ in Task { await loader.askAgain(place) } }
        for _ in 0..<1000 where server.gate == nil { await Task.yield() }
        XCTAssertEqual(server.log.count, before + 1, "\(server.log)")
        server.holds = false
        server.gate?.resume()
        for tap in taps { await tap.value }
        XCTAssertEqual(server.log.dropFirst(before).count { $0 == "messages" }, 1, "\(server.log)")
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 2)
    }

    func testFailuresWithinOnePauseCountOnce() {
        var pause = RetryPause()
        XCTAssertEqual(pause.length, .seconds(5))
        XCTAssertEqual(pause.length, .seconds(5), "asked for again before it is over")
        pause.isOver()
        XCTAssertEqual(pause.length, .seconds(10))
        for _ in 0..<20 { pause.isOver() }
        XCTAssertEqual(pause.length, .seconds(300))
        pause.reset()
        XCTAssertEqual(pause.length, .seconds(5))
    }

    func testLaterItAsksOnlyForWhatCameSince() async {
        server.answers = ["POST sync": [.success(sync([event(10)], pos: "1", base: 5)), .success(sync([event(41, in: 10)], pos: "2", initial: false))],
                          "threads": [.success(threads([]))]]
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(server.log, ["POST sync", "threads"], "the start line came with the answer")
        await loader.refresh()
        XCTAssertEqual(server.log, ["POST sync", "threads", "POST sync"])
        XCTAssertTrue((server.paths.dropFirst(2).first ?? "").contains("pos=1"))
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), .dot)
    }

    func testAForgottenPositionStartsAgainAndKeepsWhatIsKnown() async {
        server.answers = ["POST sync": [.success(sync([event(10)], pos: "1", base: 5)), .failure(Server.Refusal(status: 400)),
                                        .success(sync([event(10), event(12)], pos: "7"))],
                          "threads": [.success(threads([(10, 20)])), .success(threads([]))], "replies": [.success(["chunk": [event(20, in: 10)]])]]
        let loader = loader()
        await loader.refresh()
        await loader.refresh()
        XCTAssertEqual(server.log.filter { $0 == "POST sync" }.count, 3)
        XCTAssertFalse(server.paths.last { $0.contains("simplified") }?.contains("pos=") ?? true)
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 2)
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), .dot, "the thread known before stays")
    }

    func testARoomIsNotAnsweredForWhileSomethingIsMissing() async {
        server.answers = ["POST sync": [.success(sync([event(10)], pos: "1", base: 5)), .success(sync([], pos: "2", initial: false))],
                          "threads": [.failure(URLError(.timedOut)), .success(threads([(10, 20)]))],
                          "replies": [.success(["chunk": [event(20, in: 10)]])]]
        let loader = loader()
        await loader.refresh()
        XCTAssertNil(store.mark(roomID: room), "the threads did not come: the SDK's count stands")
        await loader.refresh()
        XCTAssertEqual(store.mark(roomID: room, root: "$10"), .dot, "asked again")
    }

    func testAReceiptOnAnEventTheServerNoLongerHas() async {
        server.answers = ["POST sync": [.success(sync([event(40), event(60)], pos: "1", receipt: (30, "main"), base: 5))],
                          "threads": [.success(threads([]))]]
        await loader().refresh()
        XCTAssertTrue(server.log.contains("event"))
        XCTAssertEqual(store.newCount(roomID: room, root: nil), 1, "404: the receipt's own time, second 50, stands in")

        store = ChatNewsStore(around: .init())
        server.answers["event"] = [.failure(URLError(.notConnectedToInternet))]
        await loader().refresh()
        XCTAssertNil(store.newCount(roomID: room, root: nil), "not reached is not gone")
    }

    func testAskedTwiceMeanwhileItLoadsOnceMoreNotTwice() async {
        server.answers = ["POST sync": [.success(sync([event(10)], pos: "1", base: 5)), .success(sync([], pos: "2", initial: false))],
                          "threads": [.success(threads([]))]]
        server.holds = true
        let loader = loader()
        let first = Task { await loader.refresh() }
        for _ in 0..<1000 where server.gate == nil { await Task.yield() }
        await loader.refresh()
        await loader.refresh()
        server.holds = false
        server.gate?.resume()
        await first.value
        XCTAssertEqual(server.log, ["POST sync", "threads", "POST sync"])
    }

    func testFlagsFromTheWebAreHandedOver() async {
        server.answers = ["POST sync": [.success(sync([event(10)], pos: "1", base: 5, flagged: ["$3"]))], "threads": [.success(threads([]))]]
        await loader().refresh()
        XCTAssertEqual(flags[room], ["$3"])
    }

    func testAfterTheEndNothingIsAsked() async {
        let loader = loader()
        loader.stop()
        await loader.refresh()
        XCTAssertEqual(server.log, [])
    }

    /// C43: what the answer brought needs no second request, and one that failed is asked again.
    func testTheAnswerHandsTheHintOverAndAFailedOneIsMissing() async {
        var hints: [Int] = []
        var answer = sync([], pos: "1", base: 1)
        answer["extensions"] = ["account_data": ["global": [["type": "de.iphoneblog.read_base", "content": ["ts": 1000]],
                                                            ["type": "de.iphoneblog.read_hint", "content": ["ts": 77]]]]]
        server.answers["POST sync"] = [.success(answer), .failure(Server.Refusal(status: 502)), .success(sync([], pos: "2", initial: false))]
        let loader = loader()
        loader.hintAnswered = { hints.append($0["ts"] as? Int ?? 0) }
        await loader.refresh()
        XCTAssertEqual(hints, [77])
        let open = loader.isIncomplete
        await loader.refresh()
        XCTAssertTrue(loader.isIncomplete, "a later request that fails leaves something out too")
        await loader.refresh()
        XCTAssertEqual(loader.isIncomplete, open)
        XCTAssertEqual(hints, [77])
    }

    // MARK: Read on another device

    func testItLooksOnlyWhereADotShowsAndOnlyInFront() async throws {
        var looked: [ChatNewsStore.Place] = []
        dots = [.init(roomID: room, root: "$1")]
        let look = StoreLook(every: .milliseconds(5), places: { [unowned self] in dots }, look: { looked.append($0) })
        look.dotsChanged()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(looked, [], "not in front yet")
        look.setInFront(true)
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertGreaterThan(looked.count, 1, "again and again while the dot shows")
        dots = []
        try await Task.sleep(for: .milliseconds(30))
        let count = looked.count
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(looked.count, count, "no dot, no look")
        dots = [.init(roomID: room, root: nil)]
        look.dotsChanged()
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertGreaterThan(looked.count, count)
        look.setInFront(false)
        try await Task.sleep(for: .milliseconds(20))
        let atEnd = looked.count
        try await Task.sleep(for: .milliseconds(40))
        XCTAssertEqual(looked.count, atEnd)
    }

    func testASlowLookIsNotDoubled() async throws {
        var running = 0, most = 0, looks = 0
        let look = StoreLook(every: .milliseconds(1), places: { [.init(roomID: "!a:x", root: nil)] }, look: { _ in
            running += 1; most = max(most, running); looks += 1
            try? await Task.sleep(for: .milliseconds(15))
            running -= 1
        })
        look.setInFront(true)
        for _ in 0..<20 { look.dotsChanged(); look.setInFront(true); try await Task.sleep(for: .milliseconds(3)) }
        look.setInFront(false)
        XCTAssertEqual(most, 1)
        XCTAssertGreaterThan(looks, 1)
    }
}
