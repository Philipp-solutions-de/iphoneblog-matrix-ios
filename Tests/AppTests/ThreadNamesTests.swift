import XCTest
@testable import iphoneblog

/// Thread names (de.iphoneblog.thread.name), by the rule the web shares (iphoneblog-wordpress
/// docs/chat.md, Interfaces, Thread names; Thorsten 2026-12-04, "Gleiche Logik in App und Web"):
/// an admin, always; the owner, unless an admin set the title; nobody else, untitled threads
/// included (#256, Thorsten 2026-12-09). Events count oldest first.
@MainActor
final class ThreadNamesTests: XCTestCase {
    private let owner = "@anna:iphoneblog.de"
    private let admin = "@admin:iphoneblog.de"
    private let mod = "@alex:iphoneblog.de"
    private let member = "@bert:iphoneblog.de"
    private let reader = "@leser:iphoneblog.de"
    private var power: ThreadNames.Power {
        ThreadNames.Power(users: [admin: 100, mod: 50, reader: -1], usersDefault: 0)
    }

    private func resolve(_ events: [(String, String)], power: ThreadNames.Power? = nil) -> ThreadNames.Resolved {
        ThreadNames.resolve(events.map { .init(sender: $0.0, name: $0.1) }, owner: owner, power: power ?? self.power)
    }

    /// #256: a member who did not start the thread names nothing, not even an untitled one.
    func testAMemberNamesNoThreadOfSomeoneElse() {
        XCTAssertNil(resolve([(member, "Von Bert")]).title)
        XCTAssertNil(resolve([(mod, "Vom Mod")]).title, "a moderator is an ordinary member")
    }

    /// Names members gave before #256 are skipped: the owner's or an admin's title shows, or none.
    func testEarlierMemberNamesAreSkipped() {
        XCTAssertEqual(resolve([(member, "Erst"), (owner, "Owner")]).title, "Owner")
        XCTAssertEqual(resolve([(owner, "Owner"), (member, "Bert")]).title, "Owner")
        XCTAssertEqual(resolve([(member, "Erst"), (admin, "Admin")]), .init(title: "Admin", byAdmin: true))
    }

    func testOwnerOrAdminName() {
        XCTAssertEqual(resolve([(owner, "Owner")]).title, "Owner")
        XCTAssertEqual(resolve([(owner, "Owner"), (owner, "Owner 2")]).title, "Owner 2")
        XCTAssertEqual(resolve([(owner, "Owner"), (admin, "Admin")]).title, "Admin")
    }

    func testAnAdminsTitleBindsTheOwner() {
        XCTAssertEqual(resolve([(admin, "Admin"), (owner, "Owner")]), .init(title: "Admin", byAdmin: true))
        XCTAssertEqual(resolve([(admin, "Admin"), (admin, "Admin 2")]).title, "Admin 2")
    }

    func testAnEmptyNameTakesTheTitleAwayAndOpensItAgain() {
        XCTAssertEqual(resolve([(owner, "Owner"), (owner, "  ")]), .init(title: nil, byAdmin: false))
        // An admin's emptied title lets the owner name the thread again, a member still not.
        XCTAssertEqual(resolve([(admin, "Admin"), (admin, ""), (owner, "Owner")]).title, "Owner")
        XCTAssertNil(resolve([(admin, "Admin"), (admin, ""), (member, "Bert")]).title)
        // A member cannot take a title away.
        XCTAssertEqual(resolve([(owner, "Owner"), (member, "")]).title, "Owner")
    }

    func testWhoMayNotWriteNamesNothing() {
        XCTAssertNil(resolve([(reader, "Leser")]).title)
        let readOnly = ThreadNames.Power(users: [admin: 100, owner: -1], usersDefault: 0)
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

    func testPowerLevelsGiveTheUserLevels() {
        XCTAssertEqual(ThreadNames.power(levels: ["users_default": 5], create: nil).usersDefault, 5)
        XCTAssertTrue(ThreadNames.power(levels: ["users": [admin: 100]], create: nil).isAdmin(admin))
    }

    func testMayRenameFollowsTheSameRule() {
        let none = ThreadNames.Resolved(), named = ThreadNames.Resolved(title: "T"), byAdmin = ThreadNames.Resolved(title: "T", byAdmin: true)
        XCTAssertFalse(ThreadNames.may(rename: member, owner: owner, state: none, power: power), "#256: not even untitled")
        XCTAssertFalse(ThreadNames.may(rename: mod, owner: owner, state: none, power: power))
        XCTAssertTrue(ThreadNames.may(rename: owner, owner: owner, state: none, power: power))
        XCTAssertTrue(ThreadNames.may(rename: admin, owner: owner, state: none, power: power))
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
