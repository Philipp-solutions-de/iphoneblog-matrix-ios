@testable import IBChatKit
import XCTest

/// A room that opened at its end without its place, and the answer that comes after (ios#587): an
/// untouched list goes to the first new post once; a touched one stays where the reader keeps it.
@MainActor
final class RoomLateAnswerTests: XCTestCase {
    private let room = "!late-\(UUID().uuidString):test"
    private var place: ChatNewsStore.Place { .init(roomID: room, root: nil) }
    private var rule: ChatVisitRule? { ChatVisits.shared.visits[place]?.rule }
    private var went: [String] = []

    override func setUp() async throws {
        try await super.setUp()
        ChatVisits.shared.open(place, start: .notFound)
        ChatVisits.shared.ways[place] = { [weak self] in self?.went.append($0) }
    }

    override func tearDown() async throws {
        ChatVisits.shared.close(place)
        try await super.tearDown()
    }

    private func late(_ answer: ChatReadStart.Start?, known: ChatNews.Opening? = .loading, mayMove: Bool = true,
                      shown: Set<String> = []) -> ChatReadStart.Late {
        ChatReadStart.late(answer: answer, known: known, mayMove: mayMove, isShown: { shown.contains($0) })
    }

    // MARK: What the answer means

    func testALateAnswerGoesToTheFirstNewPost() {
        XCTAssertEqual(late(.at("$16")), .goes("$16"))
    }

    func testNoAnswerLeavesTheButton() {
        XCTAssertEqual(late(nil), .stays)
        XCTAssertEqual(late(.notFound), .stays)
    }

    /// No answer within the limit, but the marks learned the first new post meanwhile: that counts.
    func testMarksThatLearnedTheFirstNewPostCountAsTheAnswer() {
        XCTAssertEqual(late(nil, known: .firstNew("$30")), .goes("$30"))
        XCTAssertEqual(late(.notFound, known: .firstNew("$30")), .goes("$30"))
    }

    func testNothingNewTakesTheButtonAway() {
        XCTAssertEqual(late(.end), .nothingNew)
        // Another device read it all meanwhile: the marks, asked when it moves, know better.
        XCTAssertEqual(late(.at("$16"), known: .end), .nothingNew)
    }

    /// Another device read on meanwhile: the late answer names an old post, the marks the new one.
    func testTheFirstNewPostIsTakenFreshWhenItMoves() {
        XCTAssertEqual(late(.at("$16"), known: .firstNew("$30")), .goes("$30"))
    }

    func testAReaderWhoWritesOrOpenedSomethingIsNotMoved() {
        XCTAssertEqual(late(.at("$16"), mayMove: false), .stays)
    }

    func testAFirstNewPostWholeOnScreenIsNotMovedTo() {
        XCTAssertEqual(late(.at("$16"), shown: ["$16"]), .shows("$16"))
    }

    // MARK: The move

    /// Someone writes, in a thread too: the late answer does not take the list away (ios#611).
    func testAListStaysWhileSomeoneWrites() {
        ChatVisits.shared.writes[place] = { true }
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, [])
        XCTAssertEqual(rule?.arrival, .fallback)
        ChatVisits.shared.writes[place] = { false }
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
    }

    func testAnUntouchedListGoesThereOnce() {
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, ["$16"])
        XCTAssertEqual(rule?.arrival, .readPosition)
        XCTAssertEqual(rule?.target, "$16")
        XCTAssertEqual(ChatVisits.shared.visits[place]?.firstNew, "$16")
        // A second answer does not move it again.
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, ["$16"])
    }

    /// An open thread: the app was away twice, and each time more came than fits. It goes to the first new
    /// one each time (ios#564), only not again to one that could not load.
    func testAnUntouchedListGoesThereEachTimeMoreHasCome() {
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$16", from: [.readPosition, .fallback]))
        _ = ChatVisits.shared.change(place) { $0.landed(on: "$16") }
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$30", from: [.readPosition, .fallback]))
        XCTAssertEqual(went, ["$16", "$30"])
        XCTAssertFalse(ChatVisits.shared.failedToGo(roomID: room, to: "$30"))
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$30", from: [.readPosition, .fallback]))
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$45", from: [.readPosition, .fallback]))
        XCTAssertEqual(went, ["$16", "$30", "$45"])
    }

    /// A message the reader sent from a timeline around another post brings the live one back, and
    /// the table goes to its end: their way, and a late answer leaves the list there.
    func testAMessageSentFromAroundAPostIsTheReadersWay() {
        _ = ChatVisits.shared.change(place) { $0.putAtNewest(hadMessages: true) }
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, [])
    }

    /// The room's first posts put the list at its end: nobody moved it, and the late answer may.
    func testTheRoomsFirstPostsLeaveTheListUntouched() {
        _ = ChatVisits.shared.change(place) { $0.putAtNewest(hadMessages: false) }
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, ["$16"])
    }

    func testAScrolledListStays() {
        _ = ChatVisits.shared.change(place) { $0.scrolled() }
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, [])
        XCTAssertEqual(rule?.arrival, .fallback)
    }

    /// A flick: the finger is gone, the list still runs and rows pass by, or it has just stopped.
    /// The reader moved it all the same; a late answer leaves it where it runs out.
    func testAFlickedListStaysWhileItRunsOutAndAfter() {
        let rows = [ChatVisitRule.Row(id: "$40", bottom: 700), .init(id: "$39", bottom: 650)]
        _ = ChatVisits.shared.change(place) { $0.scrolled(from: rows, visible: 0...800) }
        for top in stride(from: 39, through: 16, by: -1) {
            let passing = [ChatVisitRule.Row(id: "$\(top + 10)", bottom: 700), .init(id: "$\(top)", bottom: 100)]
            _ = ChatVisits.shared.change(place) { $0.stands(at: passing, visible: 0...800) }
            XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]), "moved while running out at \(top)")
        }
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]), "moved after it stopped")
        XCTAssertEqual(went, [])
        XCTAssertEqual(rule?.arrival, .fallback)
        XCTAssertEqual(late(.at("$16"), shown: ["$16"]), .shows("$16"), "the run brought the first new post in sight")
    }

    func testAJumpToTheEndStays() {
        ChatVisits.shared.goesToEnd(place) { _ in true }
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, [])
    }

    /// "Zum ersten Neuen" was tapped while the answer was on its way: it is there already.
    func testAfterTheButtonNothingMovesTwice() {
        ChatVisits.shared.goes(place, to: "$16", as: .readPosition)
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, [])
    }

    /// Opened at a search hit or from a notification: that is where the reader wanted to be.
    func testAListOpenedAtAHitIsNotMoved() {
        ChatVisits.shared.goes(place, to: "$3", as: .search)
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        ChatVisits.shared.goes(place, to: "$3", as: .notification)
        XCTAssertFalse(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        XCTAssertEqual(went, [])
    }

    /// The first new post is far back and its page does not load: the list stays at its end, the
    /// place is unknown again, "Zum ersten Neuen" is back, and the end reads nothing by itself.
    func testAFarBackPostThatDoesNotLoadGivesUp() {
        XCTAssertTrue(ChatVisits.shared.goesLate(place, to: "$16", from: [.fallback]))
        ChatVisits.shared.gaveUp(place, on: "$16")
        XCTAssertEqual(rule?.arrival, .fallback)
        XCTAssertNil(rule?.target)
        guard var atEnd = rule else { return XCTFail("no visit") }
        XCTAssertNil(atEnd.look(rows: [.init(id: "$40", bottom: 600), .init(id: "$39", bottom: 500)], visible: 100...700, newest: "$40").reads,
                     "the end read something by itself after the far-back post was lost")
    }

    func testNothingNewEndsTheFallback() {
        _ = ChatVisits.shared.change(place) { $0.hasNothingNew() }
        XCTAssertEqual(rule?.arrival, .readPosition)
        XCTAssertEqual(went, [])
    }
}
