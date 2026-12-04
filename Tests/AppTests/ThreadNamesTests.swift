import XCTest
@testable import iphoneblog

/// Thread names (de.iphoneblog.thread.name), by the rule the web shares (iphoneblog-wordpress
/// docs/chat.md, Interfaces, Thread names; Thorsten 2026-12-04, "Gleiche Logik in App und Web"):
/// an admin, always; the owner, unless an admin set the title; anyone who may write, while the
/// thread has no title. Events count oldest first.
@MainActor
final class ThreadNamesTests: XCTestCase {
    private let owner = "@anna:iphoneblog.de"
    private let admin = "@admin:iphoneblog.de"
    private let mod = "@alex:iphoneblog.de"
    private let member = "@bert:iphoneblog.de"
    private let reader = "@leser:iphoneblog.de"
    private var power: ThreadNames.Power {
        ThreadNames.Power(users: [admin: 100, mod: 50, reader: -1], usersDefault: 0, writeLevel: 0)
    }

    private func resolve(_ events: [(String, String)], power: ThreadNames.Power? = nil) -> ThreadNames.Resolved {
        ThreadNames.resolve(events.map { .init(sender: $0.0, name: $0.1) }, owner: owner, power: power ?? self.power)
    }

    func testAnyWriterNamesAThreadWithoutATitle() {
        XCTAssertEqual(resolve([(member, "Von Bert")]).title, "Von Bert")
        XCTAssertEqual(resolve([(mod, "Vom Mod")]).title, "Vom Mod")
    }

    func testOnlyOwnerOrAdminRenameOnceThereIsATitle() {
        XCTAssertEqual(resolve([(member, "Erst"), (member, "Wieder Bert")]).title, "Erst")
        XCTAssertEqual(resolve([(member, "Erst"), (mod, "Mod")]).title, "Erst", "a moderator is an ordinary writer")
        XCTAssertEqual(resolve([(member, "Erst"), (owner, "Owner")]).title, "Owner")
        XCTAssertEqual(resolve([(owner, "Owner"), (admin, "Admin")]).title, "Admin")
    }

    func testAnAdminsTitleBindsTheOwner() {
        XCTAssertEqual(resolve([(admin, "Admin"), (owner, "Owner")]), .init(title: "Admin", byAdmin: true))
        XCTAssertEqual(resolve([(admin, "Admin"), (admin, "Admin 2")]).title, "Admin 2")
    }

    func testAnEmptyNameTakesTheTitleAwayAndOpensItAgain() {
        XCTAssertEqual(resolve([(owner, "Owner"), (owner, "  ")]), .init(title: nil, byAdmin: false))
        // An admin's emptied title lets anyone name the thread again.
        XCTAssertEqual(resolve([(admin, "Admin"), (admin, ""), (member, "Bert")]).title, "Bert")
        // A member cannot take a title away.
        XCTAssertEqual(resolve([(owner, "Owner"), (member, "")]).title, "Owner")
    }

    func testWhoMayNotWriteNamesNothing() {
        XCTAssertNil(resolve([(reader, "Leser")]).title)
        let readOnly = ThreadNames.Power(users: [admin: 100], usersDefault: 0, writeLevel: 50)
        XCTAssertNil(resolve([(member, "Bert")], power: readOnly).title)
        XCTAssertEqual(resolve([(owner, "Owner")], power: readOnly).title, "Owner", "the owner always")
    }

    func testRoomCreatorsOfVersion12AreAdmins() {
        let power = ThreadNames.power(levels: ["users": [admin: 100]],
                                      create: ["room_version": "12", "sender": "@creator:x", "additional_creators": ["@co:x"]])
        XCTAssertTrue(power.isAdmin("@creator:x"))
        XCTAssertTrue(power.isAdmin("@co:x"))
        XCTAssertFalse(ThreadNames.power(levels: [:], create: ["room_version": "11", "sender": "@creator:x"]).isAdmin("@creator:x"))
        XCTAssertTrue(ThreadNames.power(levels: [:], create: ["room_version": "13", "sender": "@creator:x"]).isAdmin("@creator:x"))
        XCTAssertFalse(ThreadNames.power(levels: [:], create: ["room_version": "org.example.x", "sender": "@creator:x"]).isAdmin("@creator:x"))
    }

    func testPowerLevelsGiveTheWriteLevel() {
        XCTAssertEqual(ThreadNames.power(levels: ["events_default": 10], create: nil).writeLevel, 10)
        XCTAssertEqual(ThreadNames.power(levels: ["events_default": 10, "events": ["m.room.message": 20]], create: nil).writeLevel, 20)
        XCTAssertEqual(ThreadNames.power(levels: ["users_default": 5], create: nil).usersDefault, 5)
    }

    func testMayRenameFollowsTheSameRule() {
        let none = ThreadNames.Resolved(), named = ThreadNames.Resolved(title: "T"), byAdmin = ThreadNames.Resolved(title: "T", byAdmin: true)
        XCTAssertTrue(ThreadNames.may(rename: member, owner: owner, state: none, power: power))
        XCTAssertFalse(ThreadNames.may(rename: member, owner: owner, state: named, power: power))
        XCTAssertFalse(ThreadNames.may(rename: mod, owner: owner, state: named, power: power))
        XCTAssertTrue(ThreadNames.may(rename: owner, owner: owner, state: named, power: power))
        XCTAssertFalse(ThreadNames.may(rename: owner, owner: owner, state: byAdmin, power: power))
        XCTAssertTrue(ThreadNames.may(rename: admin, owner: owner, state: byAdmin, power: power))
        XCTAssertFalse(ThreadNames.may(rename: reader, owner: owner, state: none, power: power))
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

    func testRelationsPageKeepsOnlyNameEventsAndTheNextToken() throws {
        let page: [String: Any] = ["chunk": [
            ["type": "de.iphoneblog.thread.name", "sender": owner, "content": ["name": "Eins"]],
            ["type": "m.room.message", "sender": owner, "content": ["body": "x"]],
            ["type": "de.iphoneblog.thread.name", "sender": mod, "content": [:]],
        ], "next_batch": "t2"]
        let result = ThreadNames.page(try JSONSerialization.data(withJSONObject: page))
        XCTAssertEqual(result.events, [.init(sender: owner, name: "Eins")])
        XCTAssertEqual(result.next, "t2")
    }
}
