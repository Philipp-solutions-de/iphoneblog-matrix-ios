import IBChatKit
import XCTest
#if canImport(iphoneblog)
@testable import iphoneblog
#endif

/// **How often the server is asked about threads** (ios#551): someone away for weeks comes back to
/// many threads with news. The thread list names each one's newest reply, and mostly that settles
/// the dot. What it does not settle is asked for, and until then nothing is said. The server is a
/// small model here, and its log is what the tests count. Event `$n` is from second n.
@MainActor
final class ChatNewsThreadAskTests: XCTestCase {
    private nonisolated static let me = "@me:x", anna = "@anna:x", room = "!a:x"

    @MainActor
    private final class Server {
        struct Refusal: Error { let status: Int }
        /// Root → its replies, oldest first.
        var threads: [Int: [[String: Any]]] = [:]
        /// Highlights, newest first.
        var highlights: [[String: Any]] = []
        /// Own thread receipts of the first answer: root → (event, ts).
        var receipts: [Int: (event: Int, ts: Int)] = [:]
        var rules: [String: Any]? = ["override": [[String: Any]]()]
        var ignored: [String] = []
        /// The start line.
        var base = 5
        /// The answers after the first.
        var later: [[String: Any]] = []
        var failures: [String: Error] = [:]
        /// The room's newest events in the first answer; with any, there are more before them.
        var start: [[String: Any]] = []
        /// Only the pages after the first fail.
        var failsPaging: Set<String> = []
        /// The room's events before the last answer's, newest first: what a gap holds.
        var gap: [[String: Any]] = []
        var log: [String] = []
        var paths: [String] = []
        private var isFirst = true

        func count(_ name: String) -> Int { log.count { $0 == name } }

        func api(_ method: String, _ path: String, _: Data?) async throws -> Data {
            let name = path.contains("simplified_msc3575") ? "sync" : path.contains("/threads?") ? "threads"
                : path.contains("/relations/") ? "replies" : path.contains("/notifications?") ? "highlights"
                : path.contains("/event/") ? "event" : path.contains("/messages?") ? "messages" : method + " " + path
            log.append(name)
            paths.append(path)
            if let failure = failures[name] { throw failure }
            let query = URLComponents(string: path)?.queryItems ?? []
            if failsPaging.contains(name), query.contains(where: { $0.name == "from" }) { throw URLError(.timedOut) }
            let from = query.first { $0.name == "from" }?.value.flatMap(Int.init) ?? 0
            let limit = query.first { $0.name == "limit" }?.value.flatMap(Int.init) ?? 50
            func page(_ all: [[String: Any]], _ key: String, _ next: String) -> [String: Any] {
                var answer: [String: Any] = [key: Array(all.dropFirst(from).prefix(limit))]
                if from + limit < all.count { answer[next] = "\(from + limit)" }
                return answer
            }
            let answer: [String: Any]
            switch name {
            case "sync":
                answer = isFirst ? first() : later.isEmpty ? ["pos": "n"] : later.removeFirst()
                isFirst = false
            case "threads":
                let newest = threads.compactMap { root, replies in replies.last.map { (root: root, last: $0, count: replies.count) } }
                    .sorted { time($0.last) > time($1.last) }
                answer = page(newest.map { ChatNewsThreadAskTests.event($0.root, more: ["unsigned": ["m.relations": ["m.thread": [
                    "count": $0.count, "latest_event": $0.last]]]]) }, "chunk", "next_batch")
            case "replies":
                let root = threads.keys.first { path.contains("/relations/%24\($0)/") }
                answer = page((root.flatMap { threads[$0] } ?? []).reversed(), "chunk", "next_batch")
            case "messages":
                let filter = query.first { $0.name == "filter" }?.value.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any] }
                let types = filter?["types"] as? [String] ?? []
                answer = page(gap.filter { types.contains($0["type"] as? String ?? "") }, "chunk", "end")
            case "highlights": answer = page(highlights, "notifications", "next_token")
            default: throw Refusal(status: 404)
            }
            return try JSONSerialization.data(withJSONObject: answer)
        }

        private func time(_ event: [String: Any]) -> Int { event["origin_server_ts"] as? Int ?? 0 }

        private func first() -> [String: Any] {
            var content: [String: Any] = [:]
            for (root, receipt) in receipts { content["$\(receipt.event)"] = ["m.read": [ChatNewsThreadAskTests.me: ["ts": receipt.ts * 1000, "thread_id": "$\(root)"]]] }
            var global: [[String: Any]] = [["type": "de.iphoneblog.read_base", "content": ["ts": base * 1000]],
                                           ["type": "m.ignored_user_list", "content": ["ignored_users": Dictionary(uniqueKeysWithValues: ignored.map { ($0, [String: Any]()) })]]]
            if let rules { global.append(["type": "m.push_rules", "content": ["global": rules]]) }
            let member: [String: Any] = ["event_id": "$0", "sender": ChatNewsThreadAskTests.me, "type": "m.room.member", "state_key": ChatNewsThreadAskTests.me, "origin_server_ts": 0,
                                         "content": ["membership": "join"]]
            return ["pos": "1", "rooms": [ChatNewsThreadAskTests.room: ["initial": true, "timeline": start, "limited": !start.isEmpty, "prev_batch": "0", "required_state": [member]]],
                    "extensions": ["receipts": ["rooms": [ChatNewsThreadAskTests.room: ["content": content]]], "account_data": ["global": global]]]
        }
    }

    private static func event(_ n: Int, by sender: String = anna, type: String = "m.room.message", in root: Int? = nil,
                              mentions: Bool = false, more: [String: Any] = [:]) -> [String: Any] {
        var content: [String: Any] = ["body": "x", "m.mentions": mentions ? ["user_ids": [me]] : [:]]
        if let root { content["m.relates_to"] = ["rel_type": "m.thread", "event_id": "$\(root)"] }
        return ["event_id": "$\(n)", "sender": sender, "type": type, "origin_server_ts": n * 1000, "content": content].merging(more) { $1 }
    }

    /// An answer with these new events in the room.
    private func answer(_ events: [[String: Any]] = [], limited: Bool = false, receipt: (event: Int, root: Int?)? = nil,
                        ignored: [String]? = nil) -> [String: Any] {
        var extensions: [String: Any] = [:]
        if let receipt {
            extensions["receipts"] = ["rooms": [Self.room: ["content": ["$\(receipt.event)": ["m.read": [Self.me: ["ts": 99_000_000, "thread_id": receipt.root.map { "$\($0)" } ?? "main"]]]]]]]
        }
        if let ignored {
            extensions["account_data"] = ["global": [["type": "m.ignored_user_list", "content": ["ignored_users": Dictionary(uniqueKeysWithValues: ignored.map { ($0, [String: Any]()) })]]]]
        }
        let room: [String: Any] = ["timeline": events, "limited": limited, "prev_batch": "0"]
        return ["pos": "2", "rooms": events.isEmpty && !limited ? [:] : [Self.room: room], "extensions": extensions]
    }

    private func deletion(_ n: Int, of target: Int) -> [String: Any] {
        ["event_id": "$\(n)", "sender": Self.anna, "type": "m.room.redaction", "origin_server_ts": n * 1000, "content": ["redacts": "$\(target)"]]
    }

    private let server = Server()
    private let store = ChatNewsStore(around: .init())
    private var read: [String: Double] = [:]

    private func loader() -> ChatNewsLoader {
        store.around = .init(readUpTo: { [unowned self] _, scope in
            guard case .thread(let root) = scope else { return nil }
            return read[root].map { (Date(timeIntervalSince1970: $0), nil) }
        })
        return ChatNewsLoader(userID: Self.me, store: store, api: { [server] in try await server.api($0, $1, $2) },
                              status: { ($0 as? Server.Refusal)?.status }, clock: { Date(timeIntervalSince1970: 999) }, threadFlags: { _, _ in })
    }

    /// Threads 1001, 1002, …: three replies each, thread 1001's from 2010 to 2012, 1002's from 2020 …
    private func away(_ count: Int, by sender: String = anna) {
        for n in 1...count { server.threads[1000 + n] = (0..<3).map { Self.event(2000 + 10 * n + $0, by: sender, in: 1000 + n) } }
    }

    private func mark(_ root: Int) -> ChatNews.Mark? { store.mark(roomID: Self.room, root: "$\(root)") }
    private func opening(_ root: Int) -> ChatNews.Opening? { store.opening(roomID: Self.room, root: "$\(root)") }
    private func newCount(_ root: Int) -> Int? { store.newCount(roomID: Self.room, root: "$\(root)") }
    private func highlight(_ event: [String: Any], room: String = room) -> [String: Any] {
        ["room_id": room, "ts": event["origin_server_ts"] ?? 0, "event": event, "actions": ["notify"], "read": false]
    }

    // MARK: The newest reply settles the dot

    func testAwayForWeeksTheListAloneShowsEveryDot() async {
        away(190)
        await loader().refresh()
        XCTAssertEqual((1001...1190).filter { mark($0) != .dot }, [])
        XCTAssertEqual(store.mark(roomID: Self.room), .dot)
        XCTAssertEqual(server.count("replies"), 0)
        XCTAssertEqual(server.log, ["sync", "threads", "threads", "threads", "threads", "highlights"])
    }

    /// What the list does not know is not made up: no number, and no place to open at yet.
    func testTheNumberAndThePlaceAreNotKnownYet() async {
        away(60)
        await loader().refresh()
        XCTAssertNil(newCount(1005))
        XCTAssertEqual(opening(1005), .loading, "nothing is read there meanwhile (C22)")
        XCTAssertNil(store.newMention(roomID: Self.room, root: "$1005"))
    }

    func testOneReplyIsTheWholeThread() async {
        for n in 1...60 { server.threads[1000 + n] = [Self.event(2000 + n, in: 1000 + n)] }
        await loader().refresh()
        XCTAssertEqual(server.count("replies"), 0)
        XCTAssertEqual(newCount(1005), 1)
        XCTAssertEqual(opening(1005), .firstNew("$2005"))
    }

    func testAFewThreadsAreLoadedAtOnce() async {
        away(2)
        await loader().refresh()
        XCTAssertEqual(server.log, ["sync", "threads", "replies", "replies"])
        XCTAssertEqual(newCount(1001), 3)
        XCTAssertEqual(opening(1002), .firstNew("$2020"))
    }

    // MARK: A room not loaded back to its first event

    /// The thread's newest reply is among the room's latest events, its other new ones are further
    /// up than the room was read: the first load stops before them.
    private func threadWithRepliesFurtherUp(mention: Bool) {
        server.threads[1001] = [Self.event(2010, in: 1001, mentions: mention), Self.event(2011, in: 1001), Self.event(3000, in: 1001)]
        server.start = [Self.event(2990, by: Self.me), Self.event(3000, in: 1001)]
        server.gap = [Self.event(2011, in: 1001), Self.event(2010, in: 1001, mentions: mention)]
    }

    func testAtTheFirstLoadAThreadIsNotCompleteBecauseItsNewestReplyIsHere() async {
        threadWithRepliesFurtherUp(mention: true)
        await loader().refresh()
        XCTAssertEqual(newCount(1001), 3)
        XCTAssertEqual(mark(1001), .mentions(1))
        XCTAssertEqual(opening(1001), .firstNew("$2010"))
    }

    /// The same where the room's own pages were read, and stopped at my own post.
    func testAtTheFirstLoadAThreadIsNotCompleteWhereTheRoomsPagesStop() async {
        threadWithRepliesFurtherUp(mention: true)
        server.start = [Self.event(3000, in: 1001)]
        server.gap = (0..<49).map { Self.event(2999 - $0) } + [Self.event(2900, by: Self.me)] + server.gap
        await loader().refresh()
        XCTAssertEqual(newCount(1001), 3)
        XCTAssertEqual(mark(1001), .mentions(1))
    }

    func testAtTheFirstLoadTheRepliesFurtherUpKeepTheDotWhenTheNewestIsDeleted() async {
        threadWithRepliesFurtherUp(mention: false)
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark(1001), .dot)
        server.later = [answer([deletion(3001, of: 3000)])]
        await loader.refresh()
        XCTAssertEqual(mark(1001), .dot)
        XCTAssertEqual(newCount(1001), 2)
    }

    /// C4: my own post reads everything before it.
    func testMyOwnNewestReplyNeedsNoAsking() async {
        away(60)
        for n in 1...60 { server.threads[1000 + n]?.append(Self.event(2000 + 10 * n + 5, by: Self.me, in: 1000 + n)) }
        await loader().refresh()
        XCTAssertEqual(server.log, ["sync", "threads", "threads"])
        XCTAssertEqual((1001...1060).filter { mark($0) != ChatNews.Mark.none }, [])
    }

    // MARK: Receipts

    /// A receipt cannot reach a reply written after it, so nobody has to ask when its event was.
    func testReceiptsOlderThanTheNewsNeedNoTime() async {
        away(60)
        for n in 1...60 { server.receipts[1000 + n] = (event: 1500 + n, ts: 1600 + n) }
        // Read to the end: the list has the event. Read long ago and no longer listed: nothing to decide.
        for n in 61...90 {
            server.threads[1000 + n] = [Self.event(1100 + n, in: 1000 + n), Self.event(1200 + n, in: 1000 + n)]
            server.receipts[1000 + n] = (event: 1200 + n, ts: 1900)
        }
        for n in 91...120 { server.receipts[1000 + n] = (event: 100 + n, ts: 300) }
        await loader().refresh()
        XCTAssertEqual(server.count("event"), 0)
        XCTAssertEqual(server.count("replies"), 0)
        XCTAssertEqual((1001...1060).filter { mark($0) != .dot }, [])
        XCTAssertEqual((1061...1120).filter { mark($0) != ChatNews.Mark.none }, [])
    }

    /// The receipt came after the newest reply, on an event the list does not name: unknown is not read.
    func testAReceiptThatMayReachTheNewestReplyIsAskedFor() async {
        away(60)
        server.receipts[1005] = (event: 2050, ts: 9000)
        server.failures["event"] = URLError(.timedOut)
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(server.count("event"), 1)
        XCTAssertNil(mark(1005), "not reached: no answer")
        XCTAssertNil(store.mark(roomID: Self.room))

        server.failures["event"] = nil
        await loader.refresh()
        XCTAssertEqual(mark(1005), ChatNews.Mark.none, "404: the receipt's own time stands in")
        XCTAssertEqual(mark(1006), .dot)
    }

    // MARK: Pill or dot (C10)

    func testOnlyTheThreadThatMentionsMeIsLoaded() async {
        away(60)
        let mention = Self.event(2050, in: 1005, mentions: true)
        server.threads[1005]?[0] = mention
        server.highlights = [highlight(Self.event(2061, in: 1006), room: "!b:x"), highlight(mention)]
        await loader().refresh()
        XCTAssertEqual(server.paths.filter { $0.contains("/relations/") }.count, 1)
        XCTAssertEqual(mark(1005), .mentions(1))
        XCTAssertEqual(store.newMention(roomID: Self.room, root: "$1005"), "$2050")
        XCTAssertEqual(mark(1006), .dot)
        XCTAssertEqual(store.mark(roomID: Self.room), .mentions(1))
    }

    /// C27, right after the start: Für dich lists the mention, and the thread is not known yet, or
    /// only its newest reply.
    func testAThreadNotLoadedYetOpensAtTheMentionFuerDichLists() async {
        XCTAssertEqual(store.newMention(roomID: Self.room, root: "$1005", listed: "$2050"), "$2050", "nothing is known")
        away(60)
        await loader().refresh()
        XCTAssertEqual(store.newMention(roomID: Self.room, root: "$1005", listed: "$2050"), "$2050", "only the newest reply is known")
        XCTAssertNil(store.newMention(roomID: Self.room, root: "$1005", listed: nil))
    }

    /// The list of mentions is read back as far as the oldest thread needs, and no further.
    func testTheListOfMentionsIsReadBackToWhereAThreadIsRead() async {
        away(60)
        server.base = 1500
        // 200 of them, back to second 910; no thread can be new from before 1500.
        server.highlights = (0..<200).map { highlight(Self.event(2900 - $0 * 10, in: 77), room: "!b:x") }
        await loader().refresh()
        XCTAssertEqual(server.count("highlights"), 3, "one page reaches back to 2410, two to 1910, three to 1410")
        XCTAssertEqual(server.count("replies"), 0)
        XCTAssertEqual(mark(1001), .dot)
    }

    func testWithoutTheListOfMentionsEveryThreadIsAsked() async {
        away(60)
        server.failures["highlights"] = URLError(.timedOut)
        let loader = loader()
        await loader.refresh()
        XCTAssertNil(mark(1005), "not reached is not \"no mention\"")
        XCTAssertTrue(loader.isIncomplete)
        server.failures["highlights"] = Server.Refusal(status: 404)
        await loader.refresh()
        XCTAssertEqual(server.count("replies"), 60)
        XCTAssertEqual(newCount(1005), 3)
    }

    /// Where the account's rules keep a mention quiet, the server lists none.
    func testARoomSetToAusIsAskedThreadByThread() async {
        away(20)
        server.rules = ["override": [["rule_id": Self.room, "enabled": true, "actions": [String](),
                                      "conditions": [["kind": "event_match", "key": "room_id", "pattern": Self.room]]]]]
        await loader().refresh()
        XCTAssertEqual(server.count("replies"), 20)
        XCTAssertEqual(server.count("highlights"), 0)
    }

    func testRulesNotKnownOrAllOff() async {
        away(20)
        server.rules = nil
        await loader().refresh()
        XCTAssertEqual(server.count("replies"), 20)
        XCTAssertFalse(ChatHighlightRules(["override": [["rule_id": ".m.rule.master", "enabled": true]]]).reach(room: Self.room, root: "$1"))
        XCTAssertFalse(ChatHighlightRules(["override": [["rule_id": ".m.rule.is_user_mention", "enabled": false]]]).reach(room: Self.room, root: "$1"))
        let one = ChatHighlightRules(["override": [["rule_id": "quiet", "enabled": true, "actions": [String](), "conditions": [
            ["kind": "event_match", "key": #"content.m\.relates_to.event_id"#, "pattern": "$1"]]]]])
        XCTAssertFalse(one.reach(room: Self.room, root: "$1"))
        XCTAssertTrue(one.reach(room: Self.room, root: "$2"))
        // "Neue Artikel" is about the article's own post, never about a reply.
        let articles = ChatHighlightRules(["override": [["rule_id": "articles", "enabled": true, "actions": ["notify"], "conditions": [
            ["kind": "event_match", "key": "room_id", "pattern": Self.room],
            ["kind": "event_match", "key": #"content.de\.iphoneblog\.article.title"#, "pattern": "*"]]]]])
        XCTAssertTrue(articles.reach(room: Self.room, root: "$1"))
    }

    // MARK: The dot goes again, without the replies ever loaded

    private func shown(_ count: Int = 60) async -> ChatNewsLoader {
        away(count)
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark(1005), .dot)
        XCTAssertEqual(server.count("replies"), 0)
        return loader
    }

    func testReadHereOrFoundInTheStore() async {
        _ = await shown()
        read["$1005"] = 2052
        store.refresh()
        XCTAssertEqual(mark(1005), ChatNews.Mark.none)
        XCTAssertEqual(opening(1005), .end)
        XCTAssertEqual(newCount(1005), 0)
        read["$1005"] = 2051
        store.refresh()
        XCTAssertEqual(mark(1005), .dot, "read up to the last but one")
    }

    func testReadElsewhere() async {
        let loader = await shown()
        server.later = [answer(receipt: (event: 2052, root: 1005))]
        await loader.refresh()
        XCTAssertEqual(mark(1005), ChatNews.Mark.none)
        XCTAssertEqual(mark(1006), .dot)
        XCTAssertEqual(server.count("event") + server.count("replies"), 0, "the event is the newest reply, which is known")
    }

    func testMarkedRead() async {
        _ = await shown()
        XCTAssertEqual(store.changes(for: .thread("$1005"), roomID: Self.room).receipts.map(\.eventID), ["$2052"])
        let all = store.changes(for: .threads, roomID: Self.room).receipts
        XCTAssertEqual(Set(all.map(\.eventID)), Set((1...60).map { "$\(2000 + 10 * $0 + 2)" }))
        XCTAssertEqual(Set(all.map(\.scope)), Set((1001...1060).map { .thread("$\($0)") }))
        let news = ChatNews(account: .init(userID: Self.me))
        let after = news.applying(.init(receipts: all), to: store.rooms[Self.room] ?? .init(id: "", joined: nil))
        XCTAssertEqual(news.mark(of: after), ChatNews.Mark.none)
    }

    /// The newest reply is deleted: now those before it decide, so they are asked for.
    func testTheNewestReplyIsDeleted() async {
        let loader = await shown()
        server.threads[1005]?.removeLast()
        server.later = [answer([deletion(3000, of: 2052)])]
        await loader.refresh()
        XCTAssertEqual(server.count("replies"), 1)
        XCTAssertEqual(mark(1005), .dot, "two are left")
        XCTAssertEqual(newCount(1005), 2)

        server.threads[1006] = [Self.event(2060, by: Self.me, in: 1006)]
        server.later = [answer([deletion(3001, of: 2062)])]
        await loader.refresh()
        XCTAssertEqual(server.count("replies"), 2)
        XCTAssertEqual(mark(1006), ChatNews.Mark.none, "what is left is my own")
        XCTAssertEqual(mark(1007), .dot)
    }

    func testTheNewestReplyIsDeletedAndTheServerIsNotReached() async {
        let loader = await shown()
        server.later = [answer([deletion(3000, of: 2052)]), answer()]
        server.failures["replies"] = URLError(.timedOut)
        await loader.refresh()
        XCTAssertTrue(loader.isIncomplete, "asked again later")
        XCTAssertNotEqual(mark(1005), ChatNews.Mark.none, "not known is not read")
        server.failures = [:]
        await loader.refresh()
        XCTAssertEqual(mark(1005), .dot)
    }

    /// It was deleted while the app was away for long: the list comes with an older newest reply.
    func testTheNewestReplyWasDeletedInAGap() async {
        let loader = await shown()
        server.threads[1005] = [Self.event(2045, by: Self.me, in: 1005)]
        server.gap = [deletion(2999, of: 2052)]
        server.later = [answer([Self.event(3000)], limited: true)]
        await loader.refresh()
        XCTAssertEqual(mark(1005), ChatNews.Mark.none)
        XCTAssertLessThanOrEqual(server.count("replies"), 1)
        XCTAssertEqual(mark(1006), .dot)
    }

    /// Every reply was: the server lists the thread no more.
    func testAllRepliesWereDeletedInAGap() async {
        let loader = await shown()
        server.threads[1005] = nil
        server.gap = [2050, 2051, 2052].map { deletion(2900 + $0 % 10, of: $0) }.reversed()
        server.later = [answer([Self.event(3000)], limited: true)]
        await loader.refresh()
        XCTAssertEqual(mark(1005), ChatNews.Mark.none)
        XCTAssertEqual(mark(1006), .dot)
    }

    /// Further up in a loaded thread, with the room itself read on another device meanwhile.
    func testAMentionWasDeletedInAGap() async {
        away(2)
        server.threads[1001]?[1] = Self.event(2011, in: 1001, mentions: true)
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark(1001), .mentions(1))
        server.threads[1001]?.remove(at: 1)
        server.gap = (0..<60).map { Self.event(2990 - $0) } + [deletion(2900, of: 2011)]
        server.later = [answer([Self.event(3000)], limited: true, receipt: (3000, nil))]
        await loader.refresh()
        XCTAssertEqual(mark(1001), .dot)
        XCTAssertEqual(newCount(1001), 2)
        XCTAssertEqual(store.mark(roomID: Self.room), .dot)
    }

    func testTheRoomsOwnNewPostWasDeletedInAGap() async {
        server.later = [answer([Self.event(2500)]), answer([Self.event(3000, by: "@bert:x", type: "m.reaction")], limited: true)]
        let loader = loader()
        await loader.refresh()
        await loader.refresh()
        XCTAssertEqual(store.mark(roomID: Self.room), .dot)
        server.gap = [deletion(2900, of: 2500)]
        await loader.refresh()
        XCTAssertEqual(store.mark(roomID: Self.room), ChatNews.Mark.none)
    }

    /// What was known before a gap stands until the server has answered.
    func testNothingGoesBeforeTheServerHasAnswered() async {
        let loader = await shown()
        server.failures["messages"] = URLError(.timedOut)
        server.later = [answer([Self.event(3000)], limited: true)]
        await loader.refresh()
        XCTAssertEqual(mark(1005), .dot)
        XCTAssertTrue(loader.isIncomplete)
    }

    // MARK: Two gaps

    /// The first gap could not be filled before the second came: both are.
    func testAGapNotFilledIsFilledWithTheNextOne() async {
        server.later = [answer([Self.event(2500)]), answer([Self.event(3000)], limited: true), answer([Self.event(4000)], limited: true)]
        let loader = loader()
        await loader.want(.init(roomID: Self.room, root: nil)) // the room is open: every post is needed
        await loader.refresh()
        await loader.refresh()
        server.failures["messages"] = URLError(.timedOut)
        server.gap = (0..<60).map { Self.event(2990 - $0) }
        await loader.refresh()
        server.failures = [:]
        server.gap = [Self.event(3500), Self.event(3000)] + server.gap
        await loader.refresh()
        XCTAssertEqual(newCountOfRoom, 64)
        XCTAssertFalse(loader.isIncomplete)
    }

    /// The same when the first load of all did not get back to where the room is read.
    func testAFirstLoadNotFinishedIsFinishedWithTheGap() async {
        server.start = [Self.event(2500)]
        server.gap = [Self.event(2400)]
        server.failures["messages"] = URLError(.timedOut)
        server.later = [answer([Self.event(3000)], limited: true)]
        let loader = loader()
        await loader.want(.init(roomID: Self.room, root: nil))
        await loader.refresh()
        XCTAssertNil(newCountOfRoom)
        server.failures = [:]
        server.gap = [Self.event(2700), Self.event(2500), Self.event(2400)] + (0..<60).map { Self.event(2300 - $0) }
        await loader.refresh()
        XCTAssertEqual(newCountOfRoom, 64)
    }

    private var newCountOfRoom: Int? { store.newCount(roomID: Self.room, root: nil) }

    /// Pages of an answer begun before the second gap say nothing about what is in it.
    func testAnAnswerFromBeforeTheSecondGapDoesNotCoverIt() async {
        away(60)
        server.highlights = (0..<80).map { highlight(Self.event(1900 - $0, in: 77), room: "!b:x") }
        server.failsPaging = ["highlights"]
        let loader = loader()
        await loader.refresh()
        XCTAssertTrue(loader.isIncomplete)
        server.failsPaging = []
        let mention = Self.event(3400, in: 1061, mentions: true)
        server.threads[1061] = [mention, Self.event(3500, in: 1061)]
        server.highlights.insert(highlight(mention), at: 0)
        server.later = [answer([Self.event(4000, type: "m.reaction")], limited: true)]
        await loader.refresh()
        XCTAssertEqual(mark(1061), .mentions(1))
        XCTAssertEqual(mark(1005), .dot)
    }

    /// The room was read elsewhere, so its gap is not filled to the end: a thread's newest reply
    /// may be here and those before it are not.
    func testARepliedThreadInAGapThatIsNotFilledToTheEnd() async {
        away(1)
        server.receipts[1001] = (event: 2012, ts: 2013)
        let loader = loader()
        await loader.refresh()
        XCTAssertEqual(mark(1001), ChatNews.Mark.none)
        let mention = Self.event(2900, in: 1001, mentions: true), last = Self.event(3001, in: 1001)
        server.threads[1001]? += [mention, last]
        server.gap = (0..<60).map { Self.event(2990 - $0) } + [mention]
        server.later = [answer([Self.event(3000), last], limited: true, receipt: (3000, nil))]
        await loader.refresh()
        XCTAssertEqual(mark(1001), .mentions(1))
    }

    func testItsAuthorIsIgnoredAfterwards() async {
        let loader = await shown()
        for root in [1005, 1006] { server.threads[root] = [Self.event(root == 1005 ? 2050 : 2060, by: root == 1005 ? Self.me : "@bert:x", in: root)] }
        server.threads = server.threads.filter { $0.key == 1005 || $0.key == 1006 }
        server.later = [answer(ignored: [Self.anna])]
        await loader.refresh()
        XCTAssertEqual(mark(1005), ChatNews.Mark.none, "only my own and theirs")
        XCTAssertEqual(mark(1006), .dot, "somebody else's before it")
        XCTAssertEqual(mark(1007), ChatNews.Mark.none)
    }

    func testMyOwnReplyComes() async {
        let loader = await shown()
        server.later = [answer([Self.event(3000, by: Self.me, in: 1005)])]
        await loader.refresh()
        XCTAssertEqual(mark(1005), ChatNews.Mark.none)
        XCTAssertEqual(server.count("replies"), 0)
    }

    func testAMentionComesLive() async {
        let loader = await shown()
        server.later = [answer([Self.event(3000, in: 1005, mentions: true)])]
        await loader.refresh()
        XCTAssertEqual(mark(1005), .mentions(1))
        XCTAssertEqual(server.count("replies"), 0)
    }

    // MARK: Opened

    func testAnOpenedThreadIsLoadedOnce() async {
        let loader = await shown()
        let asked = server.log.count
        store.wants = { place in Task { await loader.want(place) } }
        let place = ChatNewsStore.Place(roomID: Self.room, root: "$1005")
        for _ in 0..<3 { store.complete(place) }
        for _ in 0..<1000 where newCount(1005) == nil { await Task.yield() }
        XCTAssertEqual(newCount(1005), 3)
        XCTAssertEqual(opening(1005), .firstNew("$2050"))
        XCTAssertEqual(Array(server.log.dropFirst(asked)), ["replies"])
        store.complete(place)
        await Task.yield()
        XCTAssertEqual(server.count("replies"), 1, "complete: nothing more to ask")
        XCTAssertNil(newCount(1006))
    }

    /// All was known, then the request of an opened thread fails: it is asked again (ios#626).
    func testAnOpenedThreadWhoseRequestFailsIsAskedAgain() async {
        let loader = await shown()
        XCTAssertFalse(loader.isIncomplete)
        var told = 0
        loader.leftOpen = { told += 1 }
        let place = ChatNewsStore.Place(roomID: Self.room, root: "$1005")
        server.failures["replies"] = URLError(.networkConnectionLost)
        await loader.want(place)
        XCTAssertEqual(told, 1)
        XCTAssertNil(newCount(1005))
        server.failures = [:]
        await loader.refresh() // the new try
        XCTAssertEqual(opening(1005), .firstNew("$2050"))
        XCTAssertFalse(loader.isIncomplete)
        await loader.want(place)
        await loader.want(.init(roomID: Self.room, root: "$1006"))
        XCTAssertEqual(told, 1, "answered: nothing to ask again")
    }

    func testAfterSignOutAnOpenedThreadIsNotAskedAgain() async {
        let loader = await shown()
        loader.leftOpen = { XCTFail("signed out") }
        server.failures["replies"] = URLError(.networkConnectionLost)
        loader.stop()
        await loader.want(.init(roomID: Self.room, root: "$1005"))
    }
}
