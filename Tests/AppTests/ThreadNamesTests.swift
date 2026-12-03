import XCTest
@testable import iphoneblog

/// Thread names (de.iphoneblog.thread.name): the newest name from the thread's creator or a
/// moderator counts, anybody else's is ignored; the web reads the same events.
@MainActor
final class ThreadNamesTests: XCTestCase {
    private let creator = "@anna:iphoneblog.de"
    private let mod = "@alex:iphoneblog.de"
    private let member = "@bert:iphoneblog.de"
    private var levels: [String: Int] { [mod: 50, "@admin:iphoneblog.de": 100] }

    private func pick(_ events: [(String, String)]) -> String? {
        ThreadNames.pick(events.map { .init(sender: $0.0, name: $0.1) }, creator: creator, levels: levels, defaultLevel: 0)
    }

    func testTheNewestNameOfCreatorOrModeratorCounts() {
        XCTAssertEqual(pick([(creator, "Neu"), (mod, "Alt")]), "Neu")
        XCTAssertEqual(pick([(mod, "Vom Mod"), (creator, "Alt")]), "Vom Mod")
    }

    func testAMembersNameIsIgnored() {
        XCTAssertEqual(pick([(member, "Falsch"), (creator, "Richtig")]), "Richtig")
        XCTAssertNil(pick([(member, "Falsch")]))
    }

    func testAnEmptyNameTakesTheNameAway() {
        XCTAssertNil(pick([(creator, "  "), (creator, "Alt")]))
    }

    func testUsersDefaultCanMakeEveryoneAModerator() {
        XCTAssertEqual(ThreadNames.pick([.init(sender: member, name: "Ok")], creator: creator, levels: [:], defaultLevel: 50), "Ok")
    }

    func testTheNameIsOneShortLine() {
        XCTAssertEqual(ThreadNames.clean("  Zwei\nZeilen "), "Zwei Zeilen")
        XCTAssertEqual(ThreadNames.clean(String(repeating: "x", count: 200)).count, 80)
    }

    func testContentIsAReferenceToTheStartPost() throws {
        let content = ThreadNames.content(name: " Release-Fragen ", rootEventID: "$root")
        XCTAssertEqual(content["name"] as? String, "Release-Fragen")
        let relation = try XCTUnwrap(content["m.relates_to"] as? [String: String])
        XCTAssertEqual(relation, ["rel_type": "m.reference", "event_id": "$root"])
    }

    func testRelationsPageKeepsOnlyNameEvents() throws {
        let page: [String: Any] = ["chunk": [
            ["type": "de.iphoneblog.thread.name", "sender": creator, "content": ["name": "Eins"]],
            ["type": "m.room.message", "sender": creator, "content": ["body": "x"]],
            ["type": "de.iphoneblog.thread.name", "sender": mod, "content": [:]],
        ]]
        let events = ThreadNames.events(fromRelationsPage: try JSONSerialization.data(withJSONObject: page))
        XCTAssertEqual(events, [.init(sender: creator, name: "Eins")])
    }
}
