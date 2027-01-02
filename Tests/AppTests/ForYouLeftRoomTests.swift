import XCTest
@testable import iphoneblog

/// "Für dich" leaves out the rooms the member has left (ios#556), by the same answer of the server
/// as the tab and the icon (ForYouBadge): no rows, and nothing in the number above the list.
@MainActor
final class ForYouLeftRoomTests: XCTestCase {
    private typealias Counts = ReadPushCounts.Counts
    private typealias Timeline = ReadPushCounts.Timeline

    private func note(_ id: String, room: String = "!a", thread: String? = nil, at seconds: Double,
                      unread: Bool = true) -> MentionsModel.Mention {
        MentionsModel.Mention(id: id, roomID: room, place: .channel(roomID: room, threadRoot: thread, name: "allgemein"),
                              senderID: "@a:x", senderName: "A", body: "text \(id)", date: Date(timeIntervalSince1970: seconds),
                              threadRoot: thread, unread: unread, highlight: false, isArticle: false)
    }

    private func counted(_ notes: [MentionsModel.Mention], _ server: Counts?) -> [Timeline: Int]? {
        server.map { ForYouBadge.perTimeline(server: $0, notifications: notes) }
    }

    private func rows(_ notes: [MentionsModel.Mention], _ server: Counts?) -> [ForYouModel.Conversation] {
        ForYouModel.conversations(notes, threads: [], names: [:], me: "@me:x", counted: counted(notes, server))
    }

    func testALeftRoomHasNoRowsAndCountsNothing() {
        let server = Counts(rooms: ["!a": 1], threads: [:])
        let list = [note("$1", at: 10), note("$2", room: "!left", at: 20), note("$3", room: "!left", thread: "$t", at: 30)]
        let shown = rows(list, server)
        XCTAssertEqual(shown.map(\.roomID), ["!a"])
        let above = ForYouModel.count(list, counted: counted(list, server))
        XCTAssertEqual(above, 1, "the number above the list")
        XCTAssertEqual(above, shown.reduce(0) { $0 + $1.unread }, "the rows do not add up to it")
        XCTAssertEqual(above, ForYouBadge.count(server: server, notifications: list), "not the tab's number")
    }

    /// "Alle gelesen" sends its receipts for the rows alone: none into a room the member has left.
    func testAllReadLeavesALeftRoomAlone() {
        let model = ForYouModel()
        let list = [note("$1", at: 10), note("$2", room: "!left", at: 20), note("$3", at: 5, unread: false)]
        XCTAssertEqual(model.unread(of: list).map(\.id), ["$1", "$2"], "no answer yet: all of them")
        model.setCounted(counted(list, Counts(rooms: ["!a": 1])))
        XCTAssertEqual(model.unread(of: list).map(\.id), ["$1"])
    }

    /// Before the first answer, or when it failed, nothing is left out.
    func testWithoutTheServersCountsNothingIsLeftOut() {
        let list = [note("$1", at: 10), note("$2", room: "!left", at: 20)]
        XCTAssertEqual(rows(list, nil).map(\.roomID), ["!left", "!a"])
        XCTAssertEqual(ForYouModel.count(list, counted: nil), 2)
        XCTAssertEqual(ForYouBadge.count(server: nil, notifications: list), 2, "the tab")
    }

    /// The answer comes after the list, and the room is joined again later: the list follows both,
    /// without a new list from the server.
    func testTheListFollowsEachAnswer() {
        let list = [note("$1", at: 10), note("$2", room: "!b", at: 20)]
        XCTAssertEqual(rows(list, nil).count, 2)
        XCTAssertEqual(rows(list, Counts(rooms: ["!a": 1])).map(\.roomID), ["!a"])
        XCTAssertEqual(rows(list, Counts(rooms: ["!a": 1, "!b": 1])).map(\.roomID), ["!b", "!a"], "joined again")
    }

    /// The counts reach the list through ForYouModel alone, and only when they changed. MentionsModel
    /// publishes nothing for them, so an answer does not lead to the next request (watchBadge).
    func testTheSameCountsPublishOnce() {
        let model = ForYouModel()
        var published = 0
        let watch = model.$counted.dropFirst().sink { _ in published += 1 }
        let counts = counted([note("$1", at: 10)], Counts(rooms: ["!a": 1]))
        model.setCounted(counts)
        model.setCounted(counts)
        XCTAssertEqual(published, 1)
        watch.cancel()
    }

    /// A joined room where all is read stays: the server names it, also without a count for it.
    func testAJoinedRoomWithNothingUnreadKeepsItsRow() throws {
        let answer = Data(#"{"rooms":{"join":{"!quiet":{"timeline":{"events":[]}},"!zero":{"unread_notifications":{"notification_count":0}}}}}"#.utf8)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: answer) as? [String: Any])
        let server = ReadPushCounts.counts(fromSync: json)
        let list = [note("$q", room: "!quiet", at: 20, unread: false), note("$z", room: "!zero", at: 10, unread: false),
                    note("$l", room: "!left", at: 30, unread: false)]
        XCTAssertEqual(counted(list, server)?[Timeline(roomID: "!quiet", root: nil)], 0, "no key for a joined room at 0")
        XCTAssertEqual(rows(list, server).map(\.roomID), ["!quiet", "!zero"])
        // Nothing of it in the list yet: the room still has its key.
        XCTAssertEqual(Set(counted([], server).map { $0.keys.map(\.roomID) } ?? []), ["!quiet", "!zero"])
    }
}
