import XCTest
@testable import iphoneblog

/// A place rings once, until I look (hub docs/read-state.md, C74 to C79): what the notification
/// extension decides for each push, from the server's answer and what the app group keeps.
final class RingsOnceTests: XCTestCase {
    private typealias Post = RingsOnce.Post
    private typealias Place = RingsOnce.Place
    private typealias Push = ReadPushCounts.Push

    private let room = Place(roomID: "!r", root: nil)
    private let thread = Place(roomID: "!r", root: "$t")
    private let start = Date(timeIntervalSince1970: 1_000)

    /// The server's answer: `unread` and `highlights` for one place, the room's posts oldest first.
    private func answer(_ posts: [Post], in place: Place? = nil, unread: Int, highlights: Int = 0) -> RingsOnce.Answer {
        func counts(_ count: Int) -> ReadPushCounts.Counts {
            let place = place ?? room
            return place.root == nil ? .init(rooms: ["!r": count]) : .init(rooms: ["!r": 0], threads: [place: count])
        }
        return RingsOnce.Answer(unread: counts(unread), highlights: counts(highlights), posts: posts)
    }

    private func verdict(_ event: String, in place: Place?, _ answer: RingsOnce.Answer?, _ state: RingsOnce.State = [:],
                         reportsFollowed: Bool = true) -> RingsOnce.Verdict {
        RingsOnce.verdict(event: event, place: place, answer: answer, state: state, reportsFollowed: reportsFollowed, now: start)
    }

    private func rang(_ event: String, in place: Place) -> RingsOnce.State {
        [RingsOnce.key(place): RingsOnce.Rang(event: event, at: start)]
    }

    // MARK: Followed (C74 to C77)

    func testC74TheFirstPostInAFollowedRoomRings() {
        let first = verdict("$1", in: room, answer([Post(id: "$1")], unread: 1))
        XCTAssertTrue(first.rings)
        XCTAssertTrue(first.followed)
        XCTAssertEqual(first.state, rang("$1", in: room))
    }

    func testC75AFollowedThreadRingsForItself() {
        // The room has rung and is unread; its thread is a place of its own.
        let posts = [Post(id: "$1"), Post(id: "$2", root: "$t")]
        let first = verdict("$2", in: thread, answer(posts, in: thread, unread: 1), rang("$1", in: room))
        XCTAssertTrue(first.rings)
        XCTAssertTrue(first.followed)
    }

    func testC76FurtherPostsAreSilentUntilILook() {
        var state = rang("$1", in: room)
        var posts = [Post(id: "$1")]
        for number in 2...5 {
            posts.append(Post(id: "$\(number)"))
            let next = verdict("$\(number)", in: room, answer(posts, unread: number), state)
            XCTAssertFalse(next.rings, "post \(number)")
            XCTAssertTrue(next.followed)
            state = next.state
        }
        XCTAssertEqual(state, rang("$5", in: room), "the note moves on, so the kept post stays among the newest")
    }

    func testC76OtherPostsBetweenDoNotMakeItRing() {
        // In a thread's room: other threads, the room's own posts, and one of mine.
        let posts = [Post(id: "$1", root: "$t"), Post(id: "$2"), Post(id: "$3", root: "$u"), Post(id: "$4", root: "$t", mine: true),
                     Post(id: "$5", root: "$t")]
        XCTAssertFalse(verdict("$5", in: thread, answer(posts, in: thread, unread: 2), rang("$1", in: thread)).rings)
    }

    func testC76TheEarlierPushOfThePlaceIsReplaced() {
        func push(_ id: String, _ place: Place, at seconds: Double?, followed: Bool = true) -> Push {
            Push(id: id, roomID: place.roomID, threadRoot: place.root, date: seconds.map { Date(timeIntervalSince1970: $0) }, followed: followed)
        }
        let delivered = [push("earlier", room, at: 1), push("means me", room, at: 2, followed: false), push("thread", thread, at: 1),
                         push("other room", Place(roomID: "!s", root: nil), at: 1), push("newer", room, at: 9), push("timeless", room, at: nil)]
        XCTAssertEqual(RingsOnce.replaced(delivered, by: push("now", room, at: 5)), ["earlier"])
        XCTAssertEqual(RingsOnce.replaced(delivered, by: push("now", room, at: nil)), [], "without a time: nothing known to be older")
    }

    /// ReadPushCounts' rule, "the newest N stay", with the replaced pushes gone.
    func testC76ReplacedPushesDoNotMakeAnUnreadOneGo() {
        func push(_ id: String, at seconds: Double) -> Push {
            Push(id: id, roomID: "!r", threadRoot: nil, date: Date(timeIntervalSince1970: seconds))
        }
        // Five unread; the second to fourth were replaced.
        let left = [push("means me", at: 1), push("newest", at: 5)]
        XCTAssertEqual(ReadPushCounts.read(left, counts: .init(rooms: ["!r": 5]), arriving: nil), [])
        // The first four read elsewhere: only the newest stays.
        XCTAssertEqual(ReadPushCounts.read(left, counts: .init(rooms: ["!r": 1]), arriving: nil), ["means me"])
    }

    func testC77OnceReadTheNextPostRings() {
        let posts = [Post(id: "$1"), Post(id: "$2"), Post(id: "$3")]
        XCTAssertTrue(verdict("$3", in: room, answer(posts, unread: 1), rang("$2", in: room)).rings)
    }

    func testC77ReadHalfWayIsNotLooked() {
        // Read up to the first; the second, which came silent, is still unread.
        let posts = [Post(id: "$1"), Post(id: "$2"), Post(id: "$3")]
        XCTAssertFalse(verdict("$3", in: room, answer(posts, unread: 2), rang("$2", in: room)).rings)
    }

    // MARK: Someone means me (C78, C59, C85, C108)

    func testC78AMentionRingsAgainEveryTime() {
        let posts = [Post(id: "$1"), Post(id: "$2", namesMe: true), Post(id: "$3", namesMe: true)]
        let mention = verdict("$2", in: room, answer(Array(posts.prefix(2)), unread: 2, highlights: 1), rang("$1", in: room))
        XCTAssertTrue(mention.rings)
        XCTAssertFalse(mention.followed, "no later post may replace it")
        XCTAssertTrue(verdict("$3", in: room, answer(posts, unread: 3, highlights: 2), mention.state).rings)
    }

    func testC78APostAfterAnUnreadMentionIsSilent() {
        // The place has rung, for the mention. The post itself names nobody.
        let posts = [Post(id: "$1", namesMe: true), Post(id: "$2")]
        let next = verdict("$2", in: room, answer(posts, unread: 2, highlights: 1), rang("$1", in: room))
        XCTAssertFalse(next.rings)
        XCTAssertTrue(next.followed)
    }

    func testC59AMentionOnStummRings() {
        // Only the mention notifies there, in the room and in a thread, the switch off or on.
        for (place, on) in [(room, true), (room, false), (thread, true), (thread, false)] {
            let posts = [Post(id: "$1", root: place.root), Post(id: "$2", root: place.root, namesMe: true)]
            let mention = verdict("$2", in: place, answer(posts, in: place, unread: 1, highlights: 1), reportsFollowed: on)
            XCTAssertTrue(mention.rings)
            XCTAssertFalse(mention.followed)
        }
    }

    func testC108WithMentionsOffMyNameIsAnOrdinaryPost() {
        // The server counts it, but not as one that means me.
        let posts = [Post(id: "$1"), Post(id: "$2", namesMe: true)]
        let next = verdict("$2", in: room, answer(posts, unread: 2, highlights: 0), rang("$1", in: room))
        XCTAssertFalse(next.rings)
        XCTAssertTrue(next.followed)
    }

    // MARK: Articles (C106)

    func testC106EveryArticleRingsAndACommentIsAPlace() {
        let posts = [Post(id: "$1", isArticle: true), Post(id: "$2", isArticle: true)]
        let second = verdict("$2", in: room, answer(posts, unread: 2), rang("$1", in: room), reportsFollowed: false)
        XCTAssertTrue(second.rings)
        XCTAssertFalse(second.followed)
        let comments = posts + [Post(id: "$3", root: "$t"), Post(id: "$4", root: "$t")]
        XCTAssertFalse(verdict("$4", in: thread, answer(comments, in: thread, unread: 2), rang("$3", in: thread)).rings)
    }

    // MARK: The switch (C101)

    func testC101OffWhatIFollowIsSilentAndOnItRingsAgain() {
        let first = verdict("$1", in: room, answer([Post(id: "$1")], unread: 1), reportsFollowed: false)
        XCTAssertFalse(first.rings)
        XCTAssertTrue(first.followed)
        XCTAssertEqual(first.state, [:], "it has not rung")
        let posts = [Post(id: "$1"), Post(id: "$2")]
        XCTAssertTrue(verdict("$2", in: room, answer(posts, unread: 2), first.state).rings)
    }

    // MARK: The earlier unread ones never rang

    func testNewInstallationWithUnreadPostsRings() {
        let posts = [Post(id: "$1"), Post(id: "$2")]
        XCTAssertTrue(verdict("$2", in: room, answer(posts, unread: 2)).rings)
    }

    func testC83StepChangedAndBackWithUnreadPostsRings() {
        // "$1" rang; on Normal "$2" did not notify; followed again, "$3" does.
        let posts = [Post(id: "$1"), Post(id: "$2"), Post(id: "$3")]
        XCTAssertTrue(verdict("$3", in: room, answer(posts, unread: 2), rang("$1", in: room)).rings)
        // Meanwhile on Normal, a mention: it rings as everywhere.
        let mention = [Post(id: "$1"), Post(id: "$2"), Post(id: "$3", namesMe: true)]
        XCTAssertTrue(verdict("$3", in: room, answer(mention, unread: 2, highlights: 1), rang("$1", in: room)).rings)
    }

    func testAPushLostAfterILookedRings() {
        // "$1" rang and was read; the push of "$2" never came. The count is 2, as if "$1" were unread.
        let posts = [Post(id: "$1"), Post(id: "$2"), Post(id: "$3")]
        XCTAssertTrue(verdict("$3", in: room, answer(posts, unread: 2), rang("$1", in: room)).rings)
    }

    // MARK: In doubt (C79)

    func testC79NoAnswerRings() {
        let doubt = verdict("$2", in: room, nil, rang("$1", in: room))
        XCTAssertTrue(doubt.rings)
        XCTAssertFalse(doubt.followed, "it may mean me: nothing replaces it")
        XCTAssertTrue(verdict("$2", in: room, nil, rang("$1", in: room), reportsFollowed: false).rings)
    }

    func testC79AnAnswerWithoutTheRoomThePostOrACountRings() {
        let posts = [Post(id: "$1"), Post(id: "$2")]
        let before = rang("$1", in: room)
        XCTAssertTrue(verdict("$2", in: room, RingsOnce.Answer(unread: .init(), highlights: .init(), posts: posts), before).rings)
        XCTAssertTrue(verdict("$9", in: room, answer(posts, unread: 2), before).rings)
        XCTAssertTrue(verdict("$2", in: room, answer(posts, unread: 0), before).rings)
    }

    func testC79AnUnknownThreadRings() {
        let posts = [Post(id: "$1"), Post(id: "$2", root: "$t")]
        let unknown = verdict("$2", in: nil, answer(posts, unread: 2), rang("$1", in: room))
        XCTAssertTrue(unknown.rings)
        XCTAssertEqual(unknown.state, rang("$1", in: room))
        XCTAssertTrue(verdict("$2", in: room, answer(posts, unread: 2), rang("$1", in: room)).rings, "the server says another place")
    }

    func testC79ANoteTheServersPostsDoNotReachRings() {
        XCTAssertTrue(verdict("$2", in: room, answer([Post(id: "$2")], unread: 2), rang("$1", in: room)).rings)
    }

    func testC79TwoPushesAtTheSameMoment() {
        // Everything was read, then two posts at once: each push already sees both.
        let both = answer([Post(id: "$0"), Post(id: "$1"), Post(id: "$2")], unread: 2)
        let before = rang("$0", in: room)
        let first = verdict("$1", in: room, both, before)
        XCTAssertTrue(first.rings)
        XCTAssertTrue(verdict("$2", in: room, both, before).rings, "it does not see the first one's note")
        XCTAssertFalse(verdict("$2", in: room, both, first.state).rings, "it does")
    }

    func testC79AnUnreadableNoteIsNone() throws {
        XCTAssertEqual(RingsOnce.state(from: nil), [:])
        XCTAssertEqual(RingsOnce.state(from: Data("kaputt".utf8)), [:])
        let state = rang("$1", in: thread)
        XCTAssertEqual(RingsOnce.state(from: try JSONEncoder().encode(state)), state)
    }

    func testAPushWithTheAppInFrontHasNotRung() {
        let before = RingsOnce.stored
        defer { RingsOnce.stored = before }
        RingsOnce.stored = rang("$1", in: thread).merging(rang("$2", in: room)) { $1 }
        RingsOnce.didNotRing(userInfo: ["room_id": "!r", "event_id": "$1", PushActions.threadRootKey: "$t"])
        XCTAssertEqual(RingsOnce.stored, rang("$2", in: room))
    }

    func testTheNotesStayFew() {
        var state: RingsOnce.State = [:]
        for number in 0..<(RingsOnce.kept + 5) {
            state = RingsOnce.verdict(event: "$\(number)", place: Place(roomID: "!\(number)", root: nil), answer: nil, state: state,
                                      reportsFollowed: true, now: start.addingTimeInterval(Double(number))).state
        }
        XCTAssertEqual(state.count, RingsOnce.kept)
        XCTAssertNil(state["!0|"], "the oldest goes")
        XCTAssertNotNil(state["!\(RingsOnce.kept + 4)|"])
    }

    // MARK: The server's answer

    func testTheAnswerFromASync() throws {
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(#"""
        {"rooms":{"join":{"!r":{
          "unread_notifications":{"notification_count":3,"highlight_count":1},
          "unread_thread_notifications":{"$t":{"notification_count":2,"highlight_count":0}},
          "timeline":{"events":[
            {"event_id":"$a","sender":"@bot:x","content":{"body":"x","de.iphoneblog.article":{"title":"x"},"m.mentions":{"room":true}}},
            {"event_id":"$b","sender":"@me:x","content":{"body":"x","m.mentions":{},"m.relates_to":{"rel_type":"m.thread","event_id":"$t"}}},
            {"event_id":"$c","sender":"@anna:x","content":{"body":"x","m.mentions":{"user_ids":["@me:x"]}}},
            {"event_id":"$d","sender":"@anna:x","content":{"body":"x","m.mentions":{"user_ids":["@ben:x"]}}},
            {"event_id":"$old","sender":"@anna:x","content":{"body":"x"}},
            {"event_id":"$edit","sender":"@anna:x","content":{"body":"x","m.relates_to":{"rel_type":"m.replace","event_id":"$c"}}},
            {"event_id":"$deleted","sender":"@anna:x","content":{}}
          ]}}}}}
        """#.utf8)) as? [String: Any])
        let answer = RingsOnce.answer(fromSync: json, roomID: "!r", me: "@me:x")
        XCTAssertEqual(answer.unread, .init(rooms: ["!r": 3], threads: [thread: 2]))
        XCTAssertEqual(answer.highlights, .init(rooms: ["!r": 1], threads: [thread: 0]))
        XCTAssertEqual(answer.posts, [
            Post(id: "$a", namesMe: true, isArticle: true),
            Post(id: "$b", root: "$t", mine: true),
            Post(id: "$c", namesMe: true),
            Post(id: "$d"),
            Post(id: "$old", namesMe: true),
        ])
    }

    func testTheSyncAsksForThePosts() throws {
        let path = try XCTUnwrap(ReadPushCounts.syncPath(rooms: ["!r"], posts: RingsOnce.window))
        let query = try XCTUnwrap(path.components(separatedBy: "filter=").last?.removingPercentEncoding)
        let filter = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(query.utf8)) as? [String: Any])
        let timeline = try XCTUnwrap((filter["room"] as? [String: Any])?["timeline"] as? [String: Any])
        XCTAssertEqual(timeline["limit"] as? Int, RingsOnce.window)
        XCTAssertEqual(timeline["unread_thread_notifications"] as? Bool, true)
        XCTAssertEqual((timeline["types"] as? [String])?.contains("m.room.message"), true)
    }

    func testAPushSaysWhetherItOnlyToldOfAFollowedPlace() {
        let info: [AnyHashable: Any] = ["room_id": "!r", "event_id": "$e"]
        XCTAssertEqual(Push(id: "p", userInfo: info)?.followed, false)
        XCTAssertEqual(Push(id: "p", userInfo: info.merging([PushActions.followedKey: true]) { $1 })?.followed, true)
    }
}
