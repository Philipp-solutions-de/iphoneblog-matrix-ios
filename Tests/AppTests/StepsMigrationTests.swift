import XCTest
@testable import iphoneblog

/// The backup and the way back (contract version 3, section 4).
final class StepsMigrationTests: StepRulesTestCase {
    func testTheBackupKeepsOnlyTheAccountsOwnRulesInOrder() throws {
        let backup = StepsMigration.Backup(ts: 5, build: "1.2 (300)", rules: [
            "override": [rule(".m.rule.master", notify: false), rule(room, notify: false)],
            "underride": [threadRule(room, root), rule(StepRules.alle(blog), notify: true)],
        ], hidden: ["threads": [["room_id": room, "root": root]]])
        XCTAssertEqual(ids(backup.rules, "override"), [room])
        let read = try XCTUnwrap(StepsMigration.Backup(try XCTUnwrap(JSONSerialization.jsonObject(with: backup.body) as? [String: Any])))
        XCTAssertEqual(read, backup)
        XCTAssertEqual(ids(read.rules, "underride"), [StepRules.thread(room, root), StepRules.alle(blog)])
    }

    func testTheWayBackRestoresTheRoomsRulesInTheirPlace() {
        let saved: StepRules.Rules = [
            "override": [rule(room, notify: false)],
            "room": [rule(blog, notify: false)],
            "underride": [threadRule(blog, "$f"), rule(StepRules.alle(blog), notify: true)],
        ]
        // Since: "Aus" became Stumm, the Blog's discussion was let back in, Folgen was put in order.
        var now = saved
        let start = StepRules.repairs(oneRooms: [room, blog], rules: now, hidden: [], steps: .init(), me: me, mentionsOn: true)
        now = apply(start.requests, to: now)
        now = apply(StepRules.writeThread(room: blog, root: "$f", to: .folgen, roomStep: .normal, rules: now, steps: .init(), me: me, mentionsOn: true).requests, to: now)
        let back = apply(StepsMigration.wayBack(backup: saved, now: now, rooms: [room, blog]), to: now)
        for kind in ["override", "room", "underride"] { XCTAssertEqual(ids(back, kind), ids(saved, kind), kind) }
    }

    func testTheWayBackBringsBackAThreadRuleRemovalTwoTookAndKeepsStepsChosenSince() {
        let saved: StepRules.Rules = ["underride": [threadRule(room, "$weg")]]
        // Removal 2 took $weg's rule; since then $neu was set to Folgen by hand.
        let now: StepRules.Rules = ["underride": [threadRule(room, "$neu")]]
        let back = apply(StepsMigration.wayBack(backup: saved, now: now, rooms: [room]), to: now)
        XCTAssertEqual(Set(ids(back, "underride")), [StepRules.thread(room, "$weg"), StepRules.thread(room, "$neu")])
    }

    func testTheWayBackTwiceChangesNothingMore() {
        let saved: StepRules.Rules = ["override": [rule(room, notify: false)]]
        var now = apply(StepRules.repairs(oneRooms: [room], rules: saved, hidden: [], steps: .init(), me: me, mentionsOn: true).requests, to: saved)
        now = apply(StepsMigration.wayBack(backup: saved, now: now, rooms: [room]), to: now)
        let again = apply(StepsMigration.wayBack(backup: saved, now: now, rooms: [room]), to: now)
        for kind in ["override", "room", "underride"] { XCTAssertEqual(ids(again, kind), ids(saved, kind), kind) }
    }

    /// One account with every old form at once, the mention switch off:
    /// the start converts it, a second start changes nothing, the server's own rules (the
    /// switches) stay as they were throughout, and the way back gives the rooms their rules again.
    func testAnAccountWithEverythingAtOnce() {
        let aus = "!aus:iphoneblog.de", alt = "!alt:iphoneblog.de", element = "!element:iphoneblog.de", hid = "!hid:iphoneblog.de"
        var mentionsOff = rule(".m.rule.contains_user_name", notify: true)
        mentionsOff["enabled"] = false
        let saved: StepRules.Rules = [
            "override": [rule(".m.rule.master", notify: false), mentionsOff, rule(aus, notify: false)],
            "room": [rule(alt, notify: true), rule(element, notify: false), rule(blog, notify: false)],
            "underride": [threadRule(element, "$e"), threadRule(hid, "$h"), threadRule(blog, "$b"), rule(".m.rule.message", notify: true)],
        ]
        let hidden: Set<String> = [StepRules.key(hid, "$h")]
        let ones = [aus, alt, element, hid]
        func serverOwn(_ rules: StepRules.Rules) -> [String] {
            ["override", "room", "underride"].flatMap { kind in
                (rules[kind] ?? []).filter { (StepRules.id($0) ?? "").hasPrefix(".") }.map { "\(kind) \(StepRules.id($0)!) \($0["enabled"] as? Bool ?? true)" }
            }
        }
        func own(_ rules: StepRules.Rules, _ kind: String) -> [String] { ids(rules, kind).filter { !$0.hasPrefix(".") } }

        let start = StepRules.repairs(oneRooms: ones, rules: saved, hidden: hidden, steps: .init(), me: me, mentionsOn: false)
        let after = apply(start.requests, to: saved)
        let steps = start.steps ?? .init()
        XCTAssertEqual(serverOwn(after), serverOwn(saved), "the switches stay")
        XCTAssertEqual(StepRules.room(aus, rules: after, steps: steps), .stumm, "Aus is Stumm")
        XCTAssertEqual(StepRules.room(alt, rules: after, steps: steps), .folgen)
        XCTAssertEqual(StepRules.room(element, rules: after, steps: steps), .normal)
        XCTAssertFalse(StepRules.followed(hid, "$h", rules: after), "removal 2")
        XCTAssertEqual(Set(own(after, "override")), [StepRules.lifted(element, "$e"), StepRules.lifted(blog, "$b")],
                       "a followed thread under a silent room rule rings; no mention rule while the switch is off")
        XCTAssertEqual(StepRules.repairs(oneRooms: ones, rules: after, hidden: hidden, steps: steps, me: me, mentionsOn: false).requests, [],
                       "a second start")

        let back = apply(StepsMigration.wayBack(backup: saved, now: after, rooms: ones + [blog]), to: after)
        XCTAssertEqual(serverOwn(back), serverOwn(saved), "the switches stay")
        for kind in ["override", "room"] { XCTAssertEqual(own(back, kind), own(saved, kind), kind) }
        XCTAssertEqual(Set(own(back, "underride")), Set(own(saved, "underride")))
    }
}
