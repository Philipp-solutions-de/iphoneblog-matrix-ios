import IBChatKit
import XCTest
#if canImport(iphoneblog)
@testable import iphoneblog
#endif

/// **How often the server is asked about a room's own posts** (ios#551): someone away for a while
/// comes back to rooms with hundreds of them. The newest one that can be new settles the dot; the
/// rest is read back only where a mark, a number or a place depends on it, and what is not known is
/// never read. The server here answers as the real one does: 20 events a room, the rest in pages.
/// Event `$n` is from second n.
@MainActor
final class ChatNewsRoomAskTests: XCTestCase {
    private nonisolated static let me = "@me:x", anna = "@anna:x", bert = "@bert:x", room = "!a:x"

    @MainActor
    private final class Server {
        struct Refusal: Error { let status: Int }
        /// Per room its events, oldest first.
        var rooms: [String: [[String: Any]]] = [:]
        /// Own receipts the next answer brings: room → (event, thread; nil: for all).
        var receipts: [String: [(event: Int, thread: String?)]] = [:]
        var ignored: [String] = []
        var muted: [String] = []
        var failures: [String: Error] = [:]
        /// Events no page and no answer holds, by their time.
        var known: [String: Int] = [:]
        var log: [String] = []
        /// Called before each answer.
        var watch: ((String) -> Void)?
        private var sent: [String: Int] = [:]
        /// Per room the events deleted in it.
        private var deleted: [String: Set<String>] = [:]

        func count(_ name: String) -> Int { log.count { $0.hasPrefix(name) } }

        func add(_ events: [[String: Any]], to room: String = ChatNewsRoomAskTests.room) {
            for event in events {
                rooms[room, default: []].append(event)
                if let target = (event["content"] as? [String: Any])?["redacts"] as? String { deleted[room, default: []].insert(target) }
            }
        }

        private func id(_ event: [String: Any]) -> String { event["event_id"] as? String ?? "" }
        private func time(_ event: [String: Any]) -> Int { event["origin_server_ts"] as? Int ?? 0 }
        private func root(_ event: [String: Any]) -> String? {
            let relation = (event["content"] as? [String: Any])?["m.relates_to"] as? [String: Any]
            return relation?["rel_type"] as? String == "m.thread" ? relation?["event_id"] as? String : nil
        }

        private func isDeleted(_ event: [String: Any], in room: String) -> Bool { deleted[room]?.contains(id(event)) == true }

        /// A deleted event comes without its content.
        private func served(_ event: [String: Any], in room: String) -> [String: Any] {
            isDeleted(event, in: room) ? event.merging(["content": [String: Any](), "unsigned": ["redacted_because": [String: Any]()]]) { $1 } : event
        }

        func api(_ method: String, _ path: String, _: Data?) async throws -> Data {
            let query = URLComponents(string: path)?.queryItems ?? []
            let id = (path.components(separatedBy: "/rooms/").last?.components(separatedBy: "/").first?.removingPercentEncoding) ?? ""
            let name = path.contains("simplified_msc3575") ? "sync" : path.contains("/threads?") ? "threads" : path.contains("/relations/") ? "replies"
                : path.contains("/notifications?") ? "highlights" : path.contains("/event/") ? "event" : path.contains("/messages?") ? "messages" : path
            watch?(name)
            log.append(["messages", "threads"].contains(name) ? name + " " + id : name)
            if let failure = failures[name] { throw failure }
            let from = query.first { $0.name == "from" }?.value.flatMap(Int.init), events = rooms[id] ?? []
            let answer: [String: Any]
            switch name {
            case "sync": answer = sync()
            case "messages": answer = page(events, in: id, before: from ?? events.count, filter: query.first { $0.name == "filter" }?.value ?? "")
            case "threads":
                let replies = Dictionary(grouping: events.filter { root($0) != nil && !isDeleted($0, in: id) }) { root($0) ?? "" }
                answer = ["chunk": replies.sorted { time($0.value[$0.value.count - 1]) > time($1.value[$1.value.count - 1]) }.map { root, replies in
                    ["event_id": root, "sender": ChatNewsRoomAskTests.anna, "type": "m.room.message", "origin_server_ts": 1, "content": [String: Any](),
                     "unsigned": ["m.relations": ["m.thread": ["count": replies.count, "latest_event": replies[replies.count - 1]]]]] as [String: Any]
                }]
            case "replies":
                let thread = path.components(separatedBy: "/relations/").last?.components(separatedBy: "/").first?.removingPercentEncoding
                answer = ["chunk": events.filter { root($0) == thread && !isDeleted($0, in: id) }.reversed().map { $0 }]
            case "highlights":
                let all = rooms.filter { !muted.contains($0.key) }.flatMap { room, events in
                    events.filter { (($0["content"] as? [String: Any])?["m.mentions"] as? [String: Any])?["user_ids"] != nil }.map { (room, $0) }
                }.sorted { time($0.1) > time($1.1) }
                answer = ["notifications": all.map { ["room_id": $0.0, "ts": time($0.1), "event": served($0.1, in: $0.0), "actions": ["notify"], "read": false] as [String: Any] }]
            case "event":
                let wanted = path.components(separatedBy: "/event/").last?.removingPercentEncoding
                if let time = wanted.flatMap({ known[$0] }) { answer = ["event_id": wanted ?? "", "origin_server_ts": time]; break }
                guard let event = events.first(where: { self.id($0) == wanted }) else { throw Refusal(status: 404) }
                answer = served(event, in: id)
            default: throw Refusal(status: 404)
            }
            return try JSONSerialization.data(withJSONObject: answer)
        }

        /// The token is the number of events before the page.
        private func page(_ events: [[String: Any]], in room: String, before: Int, filter: String) -> [String: Any] {
            let types = (try? JSONSerialization.jsonObject(with: Data(filter.utf8)) as? [String: Any])?["types"] as? [String] ?? []
            var end = before, chunk: [[String: Any]] = []
            while end > 0, chunk.count < 50 {
                end -= 1
                if types.contains(events[end]["type"] as? String ?? "") { chunk.append(served(events[end], in: room)) }
            }
            return end == 0 ? ["chunk": chunk] : ["chunk": chunk, "end": "\(end)"]
        }

        private func sync() -> [String: Any] {
            var answers: [String: Any] = [:]
            for (id, events) in rooms where sent[id] ?? 0 < events.count {
                let start = max(sent[id] ?? 0, events.count - 20)
                var value: [String: Any] = ["timeline": events[start...].map { served($0, in: id) }, "limited": start > sent[id] ?? 0, "prev_batch": "\(start)"]
                if sent[id] == nil {
                    value["initial"] = true
                    value["required_state"] = [["event_id": "$0", "sender": ChatNewsRoomAskTests.me, "type": "m.room.member",
                                                "state_key": ChatNewsRoomAskTests.me, "origin_server_ts": 0, "content": ["membership": "join"]]]
                }
                answers[id] = value
                sent[id] = events.count
            }
            let read = receipts.mapValues { list in
                var content: [String: [String: Any]] = [:]
                for receipt in list {
                    var mine: [String: Any] = ["ts": 9_000_000]
                    if let thread = receipt.thread { mine["thread_id"] = thread }
                    content["$\(receipt.event)"] = [receipt.thread == nil ? "m.read.private" : "m.read": [ChatNewsRoomAskTests.me: mine]]
                }
                return ["content": content]
            }
            receipts = [:]
            let quiet: [[String: Any]] = muted.map { room in
                ["rule_id": room, "enabled": true, "actions": [String](), "conditions": [["kind": "event_match", "key": "room_id", "pattern": room]]]
            }
            let global: [[String: Any]] = [["type": "de.iphoneblog.read_base", "content": ["ts": 0]],
                                           ["type": "m.push_rules", "content": ["global": ["override": quiet]]],
                                           ["type": "m.ignored_user_list", "content": ["ignored_users": Dictionary(uniqueKeysWithValues: ignored.map { ($0, [String: Any]()) })]]]
            return ["pos": "1", "rooms": answers, "extensions": ["receipts": ["rooms": read], "account_data": ["global": global]]]
        }
    }

    private static func event(_ n: Int, by sender: String = anna, type: String = "m.room.message", in root: Int? = nil,
                              mentions: Bool = false, content more: [String: Any] = [:]) -> [String: Any] {
        var content: [String: Any] = ["body": "x", "m.mentions": mentions ? ["user_ids": [me]] : [:]]
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
        return ["event_id": "$\(n)", "sender": sender, "type": type, "origin_server_ts": n * 1000, "content": content.merging(more) { $1 }]
    }

    private static func deletion(_ n: Int, of target: Int) -> [String: Any] {
        event(n, type: "m.room.redaction", content: ["redacts": "$\(target)"])
    }

    private static func reaction(_ n: Int, to target: Int) -> [String: Any] {
        event(n, by: bert, type: "m.reaction", content: ["m.relates_to": ["rel_type": "m.annotation", "event_id": "$\(target)", "key": "x"]])
    }

    private var server = Server()
    private let store = ChatNewsStore(around: .init())
    /// The app's one list of blocked people; nil: it has not said it.
    private var blocked: Set<String>?

    private func loader() -> ChatNewsLoader {
        ChatNewsLoader(userID: Self.me, store: store, api: { [server] in try await server.api($0, $1, $2) },
                       status: { ($0 as? Server.Refusal)?.status }, clock: { Date(timeIntervalSince1970: 999) }, threadFlags: { _, _ in })
    }

    /// Posts 1 to `count` by somebody else, read up to `read`.
    private func away(_ count: Int = 220, read: Int = 1, in room: String = room) {
        server.add((1...count).map { Self.event($0) }, to: room)
        server.receipts[room] = [(read, "main")]
    }

    private var mark: ChatNews.Mark? { store.mark(roomID: Self.room) }
    private var number: Int? { store.newCount(roomID: Self.room, root: nil) }
    private var opening: ChatNews.Opening? { store.opening(roomID: Self.room, root: nil) }
    private let own = ChatNewsStore.Place(roomID: room, root: nil)

    // MARK: The newest post settles the dot

    func testSixRoomsWithNewsAskForNoneOfTheirPosts() async {
        let rooms = (1...6).map { "!r\($0):x" }
        for room in rooms {
            server.add((1...221).map { $0 % 5 == 0 ? Self.event($0, in: 3) : Self.event($0) }, to: room)
            server.receipts[room] = [(1, "main")]
        }
        await loader().refresh()
        XCTAssertEqual(rooms.map { store.mark(roomID: $0) }, rooms.map { _ in .dot })
        XCTAssertEqual(server.count("messages"), 0, "\(server.log)")
        XCTAssertLessThanOrEqual(server.log.count, 1 + 6 + 6 + 1 + 6, "sync, times, threads, mentions, replies")
    }

    /// My own, an ignored person's, a deleted, an imported one, a reaction, an edit and a reply say
    /// nothing about the room's own news: what stands before them does.
    func testWhatCannotBeNewDoesNotSettleIt() async {
        server.ignored = [Self.bert]
        let quiet: [(Int) -> [[String: Any]]] = [
            { [Self.event($0, by: Self.bert)] },
            { [Self.reaction($0, to: 2)] },
            { [Self.event($0, in: 2), Self.event($0 + 1, by: Self.me, in: 2)] },
            { [Self.event($0, content: ["de.iphoneblog.imported": ["from": "x"]])] },
            { [Self.event($0, content: ["m.relates_to": ["rel_type": "m.replace", "event_id": "$2"]])] },
            { [Self.event($0), Self.deletion($0 + 1, of: $0)] },
        ]
        for (index, kind) in quiet.enumerated() {
            for hasNews in [true, false] {
                let room = "!\(index)\(hasNews):x"
                server.add([Self.event(1), Self.event(2, by: Self.me)] + (hasNews ? [Self.event(3)] : []) + (0..<30).flatMap { kind(10 + 2 * $0) }, to: room)
            }
        }
        await loader().refresh()
        for index in quiet.indices {
            XCTAssertEqual(store.mark(roomID: "!\(index)true:x"), .dot, "kind \(index)")
            XCTAssertEqual(store.mark(roomID: "!\(index)false:x"), ChatNews.Mark.none, "kind \(index)")
        }
    }

    func testMyOwnNewestPostReadsTheRoom() async {
        away()
        server.add([Self.event(300, by: Self.me)] + (301..<330).map { Self.reaction($0, to: 300) })
        await loader().refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none)
    }

    /// C24: what was written before I joined, and what a receipt for all covers.
    func testNothingIsReadBackBeyondTheReadPosition() async {
        away(220, read: 215)
        await loader().refresh()
        XCTAssertEqual(server.count("messages"), 0)
        XCTAssertEqual(number, 5, "the first answer reaches back to there")
    }

    // MARK: What settled it goes away

    /// The mark stays until the posts before it have answered.
    func testTheNewestPostIsDeleted() async {
        server.add([Self.event(1), Self.event(2, by: Self.me)] + (3...60).map { Self.reaction($0, to: 2) } + [Self.event(61)])
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark, .dot)
        XCTAssertEqual(server.count("messages"), 0)
        server.add([Self.deletion(62, of: 61)])
        server.failures["messages"] = URLError(.timedOut)
        await loader.refresh()
        XCTAssertEqual(mark, .dot, "not known is not read")
        XCTAssertTrue(loader.isIncomplete)
        server.failures = [:]
        await loader.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none, "nothing else was new")
    }

    func testItWasDeletedInAGap() async {
        server.add([Self.event(1), Self.event(2, by: Self.me)] + (3...60).map { Self.reaction($0, to: 2) } + [Self.event(61)])
        let loader = loader()
        await loader.refresh()
        server.add([Self.deletion(62, of: 61)] + (63...100).map { Self.reaction($0, to: 2) })
        server.failures["messages"] = URLError(.timedOut)
        await loader.refresh()
        XCTAssertEqual(mark, .dot)
        server.failures = [:]
        await loader.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none)
    }

    func testItsAuthorIsIgnoredAfterwards() async {
        server.add([Self.event(1), Self.event(2, by: Self.me), Self.event(3, by: Self.bert)] + (4...60).map { Self.event($0) })
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(server.count("messages"), 0)
        server.ignored = [Self.anna]
        server.failures["messages"] = URLError(.timedOut)
        await loader.refresh()
        XCTAssertEqual(mark, .dot, "not known is not read")
        server.failures = [:]
        await loader.refresh()
        XCTAssertEqual(mark, .dot, "somebody else's before them")
        XCTAssertEqual(number, 1)
    }

    /// A block from another device comes through the app's one list (ios#609): the dot goes
    /// with the list, before the next sync, and an unblock brings it back. Nothing is read.
    func testTheAppsBlockedListMovesTheDotBothWays() async {
        store.around = .init(blocked: { [unowned self] in blocked })
        server.add([Self.event(1), Self.event(2, by: Self.me), Self.event(3, by: Self.bert)])
        await loader().refresh()
        XCTAssertEqual(mark, .dot, "nobody blocked: bert's post is new")
        blocked = [Self.bert]
        store.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none, "blocked: the dot goes at once")
        blocked = []
        store.refresh()
        XCTAssertEqual(mark, .dot, "unblocked: the dot is back, the post was not read")
    }

    /// A gap in a room that is read makes no dot of its own.
    func testAGapThatCannotBeFilledInARoomThatIsRead() async {
        away(5, read: 5)
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none)
        server.add((10...60).map { Self.reaction($0, to: 5) })
        server.failures["messages"] = URLError(.timedOut)
        await loader.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none)
        XCTAssertTrue(loader.isIncomplete)
    }

    // MARK: My own post is deleted

    /// The server hands a deleted post out without its thread: seen for the first time like that, it
    /// may have stood anywhere, and says nothing about how far I read.
    func testMyOwnDeletedReplyReadsNothingInTheRoom() async {
        away(10, read: 5)
        server.add([Self.event(11, in: 3), Self.event(12, by: Self.me, in: 3), Self.deletion(13, of: 12)])
        await loader().refresh()
        XCTAssertEqual(mark, .dot)
        XCTAssertEqual(number, 5)
        XCTAssertEqual(opening, .firstNew("$6"))
        XCTAssertEqual(store.mark(roomID: Self.room, root: "$3"), .dot)
    }

    func testMyOwnDeletedReplyFurtherUpReadsNothingInTheRoom() async {
        away(100)
        server.add([Self.event(101, by: Self.me, in: 3), Self.deletion(102, of: 101)] + (103...140).map { Self.event($0) })
        let loader = loader()
        await loader.refresh()
        await loader.want(own)
        XCTAssertEqual(number, 99 + 38)
        XCTAssertEqual(opening, .firstNew("$2"))
    }

    /// In the room itself it keeps what it read only where it was seen there before.
    func testMyOwnDeletedPostCountsWhereItWasSeen() async {
        away(10, read: 5)
        server.add([Self.event(11, by: Self.me)])
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none)
        server.add([Self.deletion(12, of: 11)])
        await loader.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none)

        away(10, read: 5, in: "!b:x")
        server.add([Self.event(11, by: Self.me), Self.deletion(12, of: 11)], to: "!b:x")
        await loader.refresh()
        XCTAssertEqual(store.mark(roomID: "!b:x"), .dot, "nobody knows where it stood")
        XCTAssertEqual(store.newCount(roomID: "!b:x", root: nil), 5)
    }

    /// An edit of mine is no post of mine: not alive, not deleted later, not deleted before it came.
    /// Nor is it where the room is known back to: the posts above it are still asked for.
    func testMyOwnEditReadsNothing() async {
        let edit = Self.event(101, by: Self.me, content: ["m.relates_to": ["rel_type": "m.replace", "event_id": "$2"]])
        let start = [Self.event(1), Self.event(2, by: Self.me)] + (3...100).map { Self.event($0) } + [edit]
        for (name, deletion) in [("alive", 0), ("later", 1), ("before", 2)] {
            let id = "!\(name):x"
            server.add(start + (deletion == 2 ? [Self.deletion(102, of: 101)] : []) + (103...140).map { Self.reaction($0, to: 100) }, to: id)
        }
        // The same with the edit and what it changed among the newest events.
        server.add([Self.event(1), Self.event(2)] + [Self.event(3, by: Self.me), Self.event(4), Self.event(5, by: Self.me, content: ["m.relates_to": [
            "rel_type": "m.replace", "event_id": "$3"]])], to: "!short:x")
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(store.newCount(roomID: "!short:x", root: nil), 1)
        server.add([Self.deletion(141, of: 101)], to: "!later:x")
        server.add([Self.deletion(6, of: 5)], to: "!short:x")
        await loader.refresh()
        XCTAssertEqual(store.mark(roomID: "!short:x"), .dot)
        XCTAssertEqual(store.newCount(roomID: "!short:x", root: nil), 1)
        for id in ["!alive:x", "!later:x", "!before:x"] {
            XCTAssertEqual(store.mark(roomID: id), .dot, id)
            await loader.want(.init(roomID: id, root: nil))
            XCTAssertEqual(store.newCount(roomID: id, root: nil), 98, id)
            XCTAssertEqual(store.opening(roomID: id, root: nil), .firstNew("$3"), id)
        }
    }

    /// A receipt of the room on a post of a thread is refused.
    func testNoReceiptGoesOnADeletedPostWithoutAPlace() async {
        away(10, read: 5)
        server.add([Self.event(12, in: 3), Self.deletion(13, of: 12)])
        await loader().refresh()
        XCTAssertFalse(store.rooms[Self.room]?.posts.contains { $0.id == "$12" } ?? true)
    }

    // MARK: No number, no place and no receipt from half the posts

    func testTheNumberAndThePlaceComeWhenTheRoomOpens() async {
        away()
        let loader = loader()
        store.wants = { place in Task { await loader.want(place) } }
        await loader.refresh()
        XCTAssertNil(number)
        XCTAssertEqual(opening, .loading)
        store.complete(own)
        for _ in 0..<2000 where number == nil { await Task.yield() }
        XCTAssertEqual(number, 219)
        XCTAssertEqual(opening, .firstNew("$2"))
        let asked = server.log.count
        store.complete(own)
        for _ in 0..<200 { await Task.yield() }
        XCTAssertEqual(server.log.count, asked, "once")
    }

    /// Opened from a push before the first answer is here.
    func testARoomOpenedBeforeTheFirstAnswerIsLoadedWithIt() async {
        away()
        let loader = loader()
        store.wants = { place in Task { await loader.want(place) } }
        store.complete(own)
        for _ in 0..<200 { await Task.yield() }
        await loader.refresh()
        XCTAssertEqual(number, 219)
    }

    /// A thread's first post seen in its thread: whether it is the room's first new one is not known.
    func testAFirstPostSeenInItsThreadReadsNothingWhileTheRoomIsNotLoaded() async {
        server.add([Self.event(1), Self.event(2, by: Self.me), Self.event(3)] + (4...60).map { Self.reaction($0, to: 2) } + [Self.event(61)])
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(store.changes(for: .seen("$61", root: "$61"), roomID: Self.room).receipts, [])
        await loader.want(own)
        XCTAssertEqual(store.changes(for: .seen("$3", root: "$3"), roomID: Self.room).receipts.map(\.eventID), ["$3"])
    }

    // MARK: The same, until it is known (ios#668)

    /// Sends what is read and shows it read here at once, as the app does.
    private func reader(_ loader: ChatNewsLoader) -> (sender: ReadSender, sent: () -> [String]) {
        let name = "ChatNewsRoomAskTests", defaults = UserDefaults(suiteName: name) ?? .standard
        defaults.removePersistentDomain(forName: name)
        let state = ReadState(defaults: defaults)
        state.signIn(userID: Self.me, receipts: { _, _ in [] }, eventTime: { _, _ in nil })
        store.around = .init(readUpTo: { state.readUpTo(roomID: $0, scope: $1) }, blocked: { [unowned self] in blocked })
        store.wants = { place in Task { await loader.want(place) } }
        final class Log { var sent: [String] = [] }
        let log = Log()
        let sender = ReadSender(userID: Self.me, store: store, state: state, defaults: defaults,
                                send: { _, receipt, _ in log.sent.append(receipt.eventID + (receipt.scope == .main ? " main" : "")) },
                                isRefused: { _ in false }, clearRoomMark: { _ in }, clearThreadMark: { _, _ in })
        return (sender, { log.sent })
    }

    private func see(_ n: Int, _ sender: ReadSender) async {
        await sender.read(.seen("$\(n)", root: "$\(n)"), roomID: Self.room, date: Date(timeIntervalSince1970: Double(n)))
        for _ in 0..<200 { await Task.yield() }
    }

    /// Only posts that cannot be new stand before $61, most of them not loaded.
    private func quietRoom() {
        server.ignored = [Self.bert]
        server.add([Self.event(1), Self.event(2, by: Self.me)] + (3...60).map { Self.event($0, by: Self.bert) } + [Self.event(61)])
    }

    func testAFirstPostSeenWhilePostsAreMissingIsReadOnceTheyAreHere() async {
        quietRoom()
        let loader = loader(), (sender, sent) = reader(loader)
        await loader.refresh()
        XCTAssertEqual(server.count("messages"), 0)
        server.failures["messages"] = URLError(.timedOut)
        await see(61, sender)
        await sender.marksChanged()
        XCTAssertEqual(sent(), [], "what stands before it is not known")
        XCTAssertEqual(mark, .dot)
        server.failures = [:]
        await loader.refresh()
        await sender.marksChanged()
        XCTAssertEqual(sent(), ["$61 main"])
        XCTAssertEqual(mark, ChatNews.Mark.none)
        let asked = server.count("messages")
        await see(61, sender)
        await loader.refresh()
        await sender.marksChanged()
        XCTAssertEqual(sent(), ["$61 main"], "once")
        XCTAssertEqual(server.count("messages"), asked, "asked for once")
    }

    /// The app has said its own list, as it does in a run: the same is read, and once.
    func testTheAppsBlockedListReadsTheFirstPostToo() async {
        blocked = [Self.bert]
        quietRoom()
        let loader = loader(), (sender, sent) = reader(loader)
        await loader.refresh()
        await see(61, sender)
        await sender.marksChanged()
        XCTAssertEqual(sent(), ["$61 main"])
        XCTAssertEqual(mark, ChatNews.Mark.none)
    }

    /// The list the device kept is from before the block; the news bring the new one. The loader says
    /// so before the marks show, so the post seen is read and its dot goes.
    func testAnOldKeptListIsReplacedBeforeTheMarksShow() async {
        blocked = []
        quietRoom()
        let loader = loader(), (sender, sent) = reader(loader)
        loader.blockedAnswered = { [unowned self] in blocked = $0 }
        await loader.refresh()
        XCTAssertEqual(blocked, [Self.bert])
        await see(61, sender)
        await sender.marksChanged()
        XCTAssertEqual(sent(), ["$61 main"])
        XCTAssertEqual(mark, ChatNews.Mark.none)
    }

    /// The missing posts bring an older new one.
    func testC13AnOlderNewPostOnlyTheServerKnowsKeepsTheFirstPostNew() async {
        server.ignored = [Self.bert]
        server.add([Self.event(1), Self.event(2, by: Self.me), Self.event(3)] + (4...60).map { Self.event($0, by: Self.bert) } + [Self.event(61)])
        let loader = loader(), (sender, sent) = reader(loader)
        await loader.refresh()
        await see(61, sender)
        await sender.marksChanged()
        XCTAssertEqual(sent(), [])
        XCTAssertEqual(number, 2, "both are here now")
    }

    /// With an older new post known nothing is asked for: what is missing cannot change the answer.
    func testAnOlderNewPostThatIsKnownAsksForNothing() async {
        away(700)
        let loader = loader(), (sender, sent) = reader(loader)
        await loader.refresh()
        await see(700, sender)
        XCTAssertEqual(sent(), [])
        XCTAssertEqual(server.count("messages"), 0, "\(server.log)")
    }

    /// The server never answers for what is missing: nothing is read, and it is not asked without end.
    func testPostsThatCannotBeLoadedKeepTheFirstPostNew() async {
        quietRoom()
        let loader = loader(), (sender, sent) = reader(loader)
        await loader.refresh()
        server.failures["messages"] = URLError(.timedOut)
        await see(61, sender)
        let asked = server.count("messages")
        for _ in 0..<5 { await see(61, sender); await sender.marksChanged() }
        XCTAssertEqual(sent(), [])
        XCTAssertEqual(mark, .dot)
        XCTAssertEqual(server.count("messages"), asked, "\(server.log)")
    }

    /// C55: what was known before a gap does not count; an older new post came in it.
    func testC13AfterAGapTheFirstPostStaysNew() async {
        away(10, read: 10)
        let loader = loader(), (sender, sent) = reader(loader)
        await loader.refresh()
        server.ignored = [Self.bert]
        server.add([Self.event(20)] + (21...60).map { Self.event($0, by: Self.bert) } + [Self.event(61), Self.event(62, in: 61)])
        await loader.refresh()
        await see(61, sender)
        await sender.marksChanged()
        XCTAssertEqual(sent(), [])
        XCTAssertEqual(mark, .dot)
    }

    // MARK: Seen before a gap

    /// Nothing known after the post seen can be new, but between the two something is missing.
    func testAPostSeenBeforeAGapIsReadAndNothingBehindIt() async {
        away(10, read: 8)
        let loader = loader()
        await loader.refresh()
        server.failures["messages"] = URLError(.timedOut)
        server.add([Self.event(20)] + (21...60).map { Self.reaction($0, to: 2) })
        await loader.refresh()
        XCTAssertEqual(store.changes(for: .seen("$10", root: nil), roomID: Self.room).receipts.map(\.eventID), ["$10"])
    }

    func testMarkedRead() async {
        away()
        await loader().refresh()
        XCTAssertEqual(store.changes(for: .room, roomID: Self.room).receipts.map(\.eventID), ["$220"])
        let news = ChatNews(account: .init(userID: Self.me))
        let read = news.applying(store.changes(for: .room, roomID: Self.room), to: store.rooms[Self.room] ?? .init(id: "", joined: nil))
        XCTAssertEqual(news.mark(of: read), ChatNews.Mark.none)
        XCTAssertEqual(news.newCount(in: read), 0)
    }

    // MARK: Read on another device

    func testReadHalfWayOnAnotherDevice() async {
        away()
        let loader = loader()
        await loader.refresh()
        server.receipts[Self.room] = [(150, "main")]
        server.failures["event"] = URLError(.timedOut)
        await loader.refresh()
        XCTAssertEqual(mark, .dot, "how far it reads is not known")
        XCTAssertNil(number)
        server.failures = [:]
        await loader.refresh()
        XCTAssertEqual(mark, .dot)
        XCTAssertNil(number)
        XCTAssertEqual(server.count("messages"), 0)
        await loader.want(own)
        XCTAssertEqual(number, 70)
        XCTAssertEqual(opening, .firstNew("$151"))
    }

    func testReadToTheEndOnAnotherDevice() async {
        away()
        let loader = loader()
        await loader.refresh()
        server.receipts[Self.room] = [(220, "main")]
        await loader.refresh()
        XCTAssertEqual(mark, ChatNews.Mark.none)
        XCTAssertEqual(number, 0)
        XCTAssertEqual(server.count("messages"), 0)
    }

    // MARK: Pill or dot (C10)

    func testOnlyTheRoomThatMentionsMeIsReadBack() async {
        away(in: "!b:x")
        away()
        server.rooms[Self.room]?[99] = Self.event(100, mentions: true)
        server.rooms["!b:x"]?[0] = Self.event(1, mentions: true) // read
        await loader().refresh()
        XCTAssertEqual(mark, .mentions(1))
        XCTAssertEqual(store.mark(roomID: "!b:x"), .dot)
        XCTAssertGreaterThan(server.count("messages " + Self.room), 0)
        XCTAssertEqual(server.count("messages !b:x"), 0)
        XCTAssertEqual(server.count("highlights"), 1)
    }

    func testAMentionAmongTheNewestIsCountedWithTheOnesFurtherUp() async {
        away()
        for n in [100, 215] { server.rooms[Self.room]?[n - 1] = Self.event(n, mentions: true) }
        await loader().refresh()
        XCTAssertEqual(mark, .mentions(2))
    }

    /// Where the account's rules keep a mention quiet, the server lists none.
    func testARoomSetToAusIsReadBack() async {
        away()
        server.muted = [Self.room]
        server.rooms[Self.room]?[99] = Self.event(100, mentions: true)
        await loader().refresh()
        XCTAssertEqual(mark, .mentions(1))
        XCTAssertEqual(server.count("highlights"), 0)
    }

    func testAMentionFurtherUpWasDeletedInAGap() async {
        away(read: 210)
        server.rooms[Self.room]?[211] = Self.event(212, mentions: true)
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark, .mentions(1))
        server.add([Self.deletion(230, of: 212)] + (231...270).map { Self.event($0) })
        await loader.refresh()
        XCTAssertEqual(mark, .dot)
    }

    /// The thread came with the first gap, which could not be read; its mention was deleted in the second.
    func testAThreadsMentionFromOneGapWasDeletedInTheNext() async {
        away(5, read: 5)
        let loader = loader()
        await loader.refresh()
        server.add([Self.event(10, in: 100), Self.event(11, in: 100, mentions: true)] + (12...50).map { Self.reaction($0, to: 5) })
        server.failures["messages"] = URLError(.timedOut)
        await loader.refresh()
        server.failures = [:]
        // My own post reads the room, so nothing else asks for its gap.
        server.add([Self.deletion(60, of: 11)] + (61...100).map { Self.reaction($0, to: 5) } + [Self.event(101, by: Self.me)])
        await loader.refresh()
        XCTAssertEqual(store.mark(roomID: Self.room, root: "$100"), .dot)
        XCTAssertEqual(mark, .dot)
    }

    /// The known limit, as in threads: an old client names nobody, only the pill's link does, and
    /// the server lists no such mention. The dot is right.
    func testAMentionWithoutANameFurtherUpShowsTheDot() async {
        away()
        server.rooms[Self.room]?[99] = Self.event(100).merging(["content": ["body": "x", "formatted_body": "matrix.to/#/\(Self.me)"]]) { $1 }
        await loader().refresh()
        XCTAssertEqual(mark, .dot)
    }

    // MARK: Decided or not

    func testNoAnswerBeforeItIsDecided() async {
        for name in ["event", "highlights", "threads"] {
            server = Server()
            away()
            server.failures = [name: URLError(.timedOut)]
            let loader = loader()
            await loader.refresh()
            XCTAssertNil(mark, name)
            XCTAssertTrue(loader.isIncomplete, name)
        }
    }

    /// Without the server's list each room is read back; one it lets nobody read ends there.
    func testRefused() async {
        away()
        server.failures = ["highlights": Server.Refusal(status: 404)]
        await loader().refresh()
        XCTAssertEqual(number, 219)
        server.failures["messages"] = Server.Refusal(status: 403)
        store.forget()
        let loader = loader()
        for name in ["one", "two"] {
            server.rooms = [:]
            away(in: "!\(name):x")
            await loader.refresh()
            XCTAssertEqual(store.mark(roomID: "!\(name):x"), .dot)
        }
        XCTAssertFalse(loader.isIncomplete)
    }

    /// The first load says of each room what it knows as soon as it does.
    func testRoomsShowOneByOne() async {
        for n in 1...3 { away(in: "!r\(n):x") }
        server.muted = ["!r1:x", "!r2:x", "!r3:x"] // each is read back
        var shown: [Int] = []
        server.watch = { [store] name in if name == "messages" { shown.append(store.rooms.count) } }
        await loader().refresh()
        XCTAssertEqual(store.rooms.count, 3)
        XCTAssertEqual(Set(shown), [0, 1, 2])
        XCTAssertEqual(shown, shown.sorted())
    }

    // MARK: Against the whole truth

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return (state >> 33) ^ (state << 31)
        }
    }

    /// Whatever happens in a room, its marks are those of somebody who has every post; numbers and
    /// places are the same or not there.
    func testItSaysWhatSomebodyWithEveryPostWouldSay() async {
        for seed in 1...150 {
            var dice = Dice(state: UInt64(seed))
            let server = Server(), store = ChatNewsStore(around: .init()), news = ChatNews(account: .init(userID: Self.me, readBase: Date(timeIntervalSince1970: 0)))
            if seed % 5 == 0 { server.muted = [Self.room] }
            let loader = ChatNewsLoader(userID: Self.me, store: store, api: { try await server.api($0, $1, $2) }, status: { ($0 as? Server.Refusal)?.status },
                                        threadFlags: { _, _ in })
            var truth = ChatNews.Room(id: Self.room, joined: Date(timeIntervalSince1970: 0)), n = 0, all: [ChatNews.Post] = []
            for step in 1...6 {
                for _ in 0..<Int.random(in: 1...70, using: &dice) {
                    n += 1
                    let sender = Int.random(in: 0..<40, using: &dice) == 0 ? Self.me : Self.anna
                    let root = Int.random(in: 0..<4, using: &dice) == 0 ? Int.random(in: 100_001...100_003, using: &dice) : nil
                    let mention = sender != Self.me && Int.random(in: 0..<50, using: &dice) == 0
                    switch Int.random(in: 0..<10, using: &dice) {
                    case 0: server.add([Self.reaction(n, to: 1)])
                    case 1:
                        guard let old = all.suffix(30).filter({ $0.sender != Self.me }).randomElement(using: &dice) else { continue }
                        server.add([Self.deletion(n, of: Int(old.id.dropFirst()) ?? 0)])
                        Self.delete(old.id, in: &truth)
                    default:
                        server.add([Self.event(n, by: sender, in: root, mentions: mention)])
                        let post = ChatNews.Post(id: "$\(n)", sender: sender, date: Date(timeIntervalSince1970: Double(n)), root: root.map { "$\($0)" }, mentionsMe: mention)
                        all.append(post)
                        Self.add(post, to: &truth)
                    }
                }
                if Int.random(in: 0..<2, using: &dice) == 0, let seen = all.suffix(80).randomElement(using: &dice) {
                    let scope: ChatNews.Scope = seen.root.map { .thread($0) } ?? .main
                    server.receipts[Self.room] = [(Int(seen.id.dropFirst()) ?? 0, seen.root ?? "main")]
                    truth.receipts.append(.init(scope, eventID: seen.id, time: seen.date))
                }
                if Int.random(in: 0..<8, using: &dice) == 0 { await loader.want(own) }
                // Now and then something cannot be asked; the next time makes up for it.
                let failing = ["messages", "highlights", "threads", "event", "replies"].randomElement(using: &dice) ?? ""
                server.failures = Int.random(in: 0..<4, using: &dice) == 0 ? [failing: URLError(.timedOut)] : [:]
                await loader.refresh()
                guard server.rooms[Self.room] != nil, server.failures.isEmpty else { continue }
                let at = "seed \(seed), step \(step)"
                XCTAssertEqual(store.mark(roomID: Self.room), news.mark(of: truth), at)
                for thread in truth.threads { XCTAssertEqual(store.mark(roomID: Self.room, root: thread.root), news.mark(of: thread, in: truth), at + thread.root) }
                if let count = store.newCount(roomID: Self.room, root: nil) { XCTAssertEqual(count, news.newCount(in: truth), at) }
                if let opening = store.opening(roomID: Self.room, root: nil), opening != .loading { XCTAssertEqual(opening, news.opening(truth), at) }
                if let first = truth.posts.first(where: { news.state(of: $0, in: truth) == .new }), let last = truth.posts.last, first.id != last.id {
                    XCTAssertEqual(store.changes(for: .seen(last.id, root: last.id), roomID: Self.room).receipts, [], at)
                }
            }
        }
    }

    private static func add(_ post: ChatNews.Post, to room: inout ChatNews.Room) {
        guard let root = post.root else { room.posts.append(post); return }
        if !room.threads.contains(where: { $0.root == root }) { room.threads.append(.init(root: root, replies: [])) }
        for index in room.threads.indices where room.threads[index].root == root { room.threads[index].replies.append(post) }
    }

    private static func delete(_ id: String, in room: inout ChatNews.Room) {
        for index in room.posts.indices where room.posts[index].id == id { room.posts[index].isDeleted = true }
        for thread in room.threads.indices {
            for index in room.threads[thread].replies.indices where room.threads[thread].replies[index].id == id { room.threads[thread].replies[index].isDeleted = true }
        }
    }

    // MARK: A new post nobody has answered (C1, hub#257)

    /// The account's own state on top, as the app has it.
    private func session(_ settings: ChatSteps.Settings = .init()) -> (loader: ChatNewsLoader, sender: ReadSender, store: ChatNewsStore) {
        let defaults = UserDefaults(suiteName: "NewPost")! // swiftlint:disable:this force_unwrapping
        defaults.removePersistentDomain(forName: "NewPost")
        let state = ReadState(defaults: defaults)
        state.signIn(userID: Self.me, receipts: { _, _ in [] }, eventTime: { _, _ in nil })
        let store = ChatNewsStore(around: .init(readUpTo: { state.readUpTo(roomID: $0, scope: $1) }, steps: { settings }))
        let loader = ChatNewsLoader(userID: Self.me, store: store, api: { [server] in try await server.api($0, $1, $2) },
                                    status: { ($0 as? Server.Refusal)?.status }, clock: { Date(timeIntervalSince1970: 999) }, threadFlags: { _, _ in })
        let sender = ReadSender(userID: Self.me, store: store, state: state, defaults: defaults, send: { _, _, _ in }, isRefused: { _ in true },
                                clearRoomMark: { _ in }, clearThreadMark: { _, _ in })
        return (loader, sender, store)
    }

    /// The cards in "Aufholen": "room", or a thread's root.
    private func cards(_ store: ChatNewsStore) -> [String] {
        CatchUpGroups.current(in: store, .init(rooms: [Self.room])).map { $0.root ?? "room" }.sorted()
    }

    /// Everything is read: two posts, and three replies to the first.
    private func readRoom() {
        server.add([Self.event(1), Self.event(2)] + (3...5).map { Self.event($0, in: 1) })
        server.receipts[Self.room] = [(2, "main"), (5, "$1")]
    }

    func testC1ANewPostWithoutAReplyIsNewInItsRoom() async {
        readRoom()
        let app = session()
        await app.loader.refresh()
        XCTAssertEqual(app.store.mark(roomID: Self.room), ChatNews.Mark.none)
        XCTAssertEqual(cards(app.store), [])
        server.add([Self.event(10)])
        await app.loader.refresh()
        XCTAssertEqual(app.store.mark(roomID: Self.room), .dot)
        XCTAssertEqual(cards(app.store), ["room"])
    }

    func testC1ANewPostWithAReplyAtOnceIsNewInItsRoomToo() async {
        readRoom()
        let app = session()
        await app.loader.refresh()
        server.add([Self.event(10), Self.event(11, by: Self.bert, in: 10)])
        await app.loader.refresh()
        XCTAssertEqual(cards(app.store), ["$10", "room"])
        // "Gelesen" on the thread's card reads its replies, not the post in the room.
        await app.sender.read(.marked("$11", root: "$10"), roomID: Self.room, date: Date(timeIntervalSince1970: 11))
        XCTAssertEqual(app.store.mark(roomID: Self.room), .dot)
        XCTAssertEqual(cards(app.store), ["room"])
    }

    func testC1ReadingAndAnsweringInAnotherThreadLeavesTheNewPostNew() async {
        readRoom()
        let app = session()
        await app.loader.refresh()
        server.add([Self.event(10), Self.event(11, in: 1)])
        await app.loader.refresh()
        XCTAssertEqual(cards(app.store), ["$1", "room"])
        for id in ["$11", "$1"] { await app.sender.read(.seen(id, root: "$1"), roomID: Self.room, date: Date(timeIntervalSince1970: id == "$1" ? 1 : 11)) }
        server.add([Self.event(12, by: Self.me, in: 1), Self.reaction(13, to: 10)])
        await app.loader.refresh()
        XCTAssertEqual(app.store.mark(roomID: Self.room), .dot)
        XCTAssertEqual(cards(app.store), ["room"])
    }

    /// Away or started anew, with more replies since than one answer holds: the post is in no answer, only further back.
    func testC1ANewPostBehindManyRepliesIsNewAfterAGapAndAfterAStart() async {
        readRoom()
        let app = session()
        await app.loader.refresh()
        server.add([Self.event(10)] + (11...80).map { Self.event($0, in: 1) })
        await app.loader.refresh()
        XCTAssertEqual(app.store.mark(roomID: Self.room), .dot)
        XCTAssertEqual(cards(app.store), ["$1", "room"], "after a gap")
        await app.sender.read(.thread("$1"), roomID: Self.room)
        XCTAssertEqual(cards(app.store), ["room"], "and still once the thread is read")

        let all = server.rooms
        server = Server()
        server.rooms = all
        server.receipts[Self.room] = [(2, "main"), (80, "$1")]
        let started = session()
        await started.loader.refresh()
        XCTAssertEqual(started.store.mark(roomID: Self.room), .dot, "after a start")
        XCTAssertEqual(cards(started.store), ["room"])
    }

    /// Read on another device up to an event this one does not have, and the server does not say when that
    /// was: a post from after that reading is new all the same, not only a reply in a thread. One from
    /// before it may be read, and shows once the server has answered.
    func testC1ANewPostIsNewThoughTheTimeOfTheLastReceiptIsNotKnown() async {
        for thread in ["main", nil] {
            server = Server()
            readRoom()
            let app = session()
            await app.loader.refresh()
            // Receipts here are sent at second 9000.
            server.failures["event"] = Server.Refusal(status: 500)
            server.receipts[Self.room] = [(500, thread)]
            server.add([Self.event(800)])
            await app.loader.refresh()
            XCTAssertEqual(cards(app.store), [], "read or not, nobody knows")
            server.add([Self.event(9001), Self.event(9002, in: 1)])
            await app.loader.refresh()
            XCTAssertEqual(cards(app.store), ["$1", "room"], thread ?? "all")
            XCTAssertEqual(app.store.newCount(roomID: Self.room, root: nil), 1)
            // The answer comes: read up to second 500.
            server.failures = [:]
            server.known["$500"] = 500_000
            await app.loader.refresh()
            XCTAssertEqual(app.store.newCount(roomID: Self.room, root: nil), 2)
        }
    }

    /// What does take it away, as the rules have it.
    func testC1WhatEndsANewPost() async {
        for (name, change) in [
            ("my own later post (C4)", { (server: Server) in server.add([Self.event(12, by: Self.me)]) }),
            ("read on another device (C42)", { $0.receipts[Self.room] = [(10, "main")] }),
            ("everything read on another device (C46)", { $0.receipts[Self.room] = [(11, nil)] }),
        ] as [(String, (Server) -> Void)] {
            server = Server()
            readRoom()
            let app = session()
            await app.loader.refresh()
            server.add([Self.event(10), Self.event(11, in: 1)])
            await app.loader.refresh()
            XCTAssertEqual(cards(app.store), ["$1", "room"], name)
            change(server)
            await app.loader.refresh()
            XCTAssertFalse(cards(app.store).contains("room"), name)
        }
    }

    /// The one setting that shows a thread's replies and not a new post: the room on Stumm, the thread let back in (C57, C100).
    func testC57InAMutedRoomOnlyAThreadLetBackInIsThere() async {
        readRoom()
        let app = session(.init(rooms: [Self.room: .muted], lifted: [ChatSteps.key(Self.room, "$1")]))
        await app.loader.refresh()
        server.add([Self.event(10), Self.event(11, in: 1)])
        await app.loader.refresh()
        XCTAssertEqual(cards(app.store), ["$1"])
        XCTAssertEqual(app.store.mark(roomID: Self.room), ChatNews.Mark.none)
    }

    // MARK: A long thread read to its end (C28, hub#220)

    /// 14 posts fill the space between the bars, the newest of them at its lower edge.
    private func screen(endingAt newest: Int) -> [ChatVisitRule.Row] {
        (0..<14).map { .init(id: "$\(newest - $0)", bottom: 694 - CGFloat($0) * 40) }
    }

    private let visible: ClosedRange<CGFloat> = 100...700

    /// 70 new replies, more than one answer holds and five times what fits on the screen.
    private func longThread(threadsOnly: Bool = false) async -> (loader: ChatNewsLoader, sender: ReadSender, store: ChatNewsStore) {
        readRoom()
        let app = session()
        await app.loader.refresh()
        server.add((10...79).map { Self.event($0, in: 1) })
        await app.loader.refresh()
        assertMarks(app.store, .dot, cards: ["$1"], "before", threadsOnly: threadsOnly)
        return app
    }

    /// On the thread, its room and "Threads", and what is in "Aufholen".
    private func assertMarks(_ store: ChatNewsStore, _ mark: ChatNews.Mark, cards: [String], _ text: String, threadsOnly: Bool = false, line: UInt = #line) {
        XCTAssertEqual(store.mark(roomID: Self.room, root: "$1"), mark, "the thread, \(text)", line: line)
        XCTAssertEqual(store.mark(roomID: Self.room), mark, "the room, \(text)", line: line)
        XCTAssertEqual(store.threadsMark(in: [Self.room]), mark, "Threads, \(text)", line: line)
        XCTAssertEqual(self.cards(store).filter { !threadsOnly || $0 != "room" }, cards, "Aufholen, \(text)", line: line)
    }

    private func read(_ look: ChatVisitRule.Look, _ app: (loader: ChatNewsLoader, sender: ReadSender, store: ChatNewsStore)) async {
        guard let id = look.reads, let second = Int(id.dropFirst()) else { return }
        await app.sender.read(.seen(id, root: "$1"), roomID: Self.room, date: Date(timeIntervalSince1970: TimeInterval(second)))
    }

    /// Opened at the first new reply and scrolled down: the marks stay until the end was on screen, then all go.
    func testC28ALongThreadScrolledToItsEndLeavesNoMark() async {
        let app = await longThread()
        await app.loader.want(.init(roomID: Self.room, root: "$1"))
        XCTAssertEqual(app.store.opening(roomID: Self.room, root: "$1"), .firstNew("$10"))
        var visit = ChatVisitRule(target: "$10")
        visit.landed(on: "$10")
        await read(visit.look(rows: screen(endingAt: 23), visible: visible, newest: "$79", firstNew: "$10"), app)
        XCTAssertEqual(app.store.opening(roomID: Self.room, root: "$1"), .firstNew("$24"))
        assertMarks(app.store, .dot, cards: ["$1"], "at its first new replies")
        visit.scrolled(from: screen(endingAt: 23), visible: visible)
        await read(visit.look(rows: screen(endingAt: 79), visible: visible, newest: "$79", firstNew: "$24"), app)
        assertMarks(app.store, .none, cards: [], "at its end")
        await app.loader.refresh()
        assertMarks(app.store, .none, cards: [], "after the next answer")
    }

    /// The server does not name the replies: opened at the end nothing is read, until the reader has been up and back.
    /// The room has a gap then, and "Aufholen" shows a card for its own posts too; this is about the thread.
    func testC28ALongThreadWhoseRepliesAreNotAllKnownIsReadAtItsEndToo() async {
        server.failures["replies"] = Server.Refusal(status: 500)
        let app = await longThread(threadsOnly: true)
        var visit = ChatVisitRule(arrival: .fallback)
        await read(visit.look(rows: screen(endingAt: 79), visible: visible, newest: "$79"), app)
        assertMarks(app.store, .dot, cards: ["$1"], "opened at its end", threadsOnly: true)
        visit.scrolled(from: screen(endingAt: 79), visible: visible)
        visit.touches(end: "$79", endBottom: 694, visible: visible)
        visit.moves(endBottom: 1494, overscroll: 0, visible: visible)
        await read(visit.look(rows: screen(endingAt: 59), visible: visible, newest: "$79"), app)
        assertMarks(app.store, .dot, cards: ["$1"], "further up", threadsOnly: true)
        visit.scrolled(from: screen(endingAt: 59), visible: visible)
        await read(visit.look(rows: screen(endingAt: 79), visible: visible, newest: "$79"), app)
        assertMarks(app.store, .none, cards: [], "back at its end", threadsOnly: true)
    }
}
