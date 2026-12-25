import XCTest
@testable import iphoneblog

/// Stumm, Normal and Folgen (contract version 2): reading, writing, every start's repairs. A small
/// fake server applies the requests as Synapse does: a PUT without a parameter goes on top of its
/// kind, one with `after=` below that rule, a known rule moves (mute-server-probe.md).
class StepRulesTestCase: XCTestCase {
    let room = "!raum:iphoneblog.de", blog = "!blog:iphoneblog.de", root = "$wurzel", me = "@ich:iphoneblog.de"

    func rule(_ id: String, notify: Bool, conditions: [[String: Any]]? = nil) -> [String: Any] {
        var out: [String: Any] = ["rule_id": id, "enabled": true, "actions": notify ? ["notify"] : []]
        if let conditions { out["conditions"] = conditions }
        return out
    }

    func threadRule(_ room: String, _ root: String) -> [String: Any] {
        rule(StepRules.thread(room, root), notify: true, conditions: StepRules.threadConditions(room, root))
    }

    func apply(_ requests: [StepRules.Request], to rules: StepRules.Rules) -> StepRules.Rules {
        var rules = rules
        for request in requests {
            switch request {
            case .delete(let kind, let id):
                rules[kind] = (rules[kind] ?? []).filter { StepRules.id($0) != id }
            case .put(let kind, let id, let body, let after):
                var list = (rules[kind] ?? []).filter { StepRules.id($0) != id }
                var new = (try? JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any]) ?? [:]
                new["rule_id"] = id
                new["enabled"] = true
                if let after, let at = list.firstIndex(where: { StepRules.id($0) == after }) { list.insert(new, at: at + 1) } else { list.insert(new, at: 0) }
                rules[kind] = list
            }
        }
        return rules
    }

    func ids(_ rules: StepRules.Rules, _ kind: String) -> [String] { (rules[kind] ?? []).compactMap(StepRules.id) }

}

final class StepRulesTests: StepRulesTestCase {
    // MARK: Reading a room

    func testNoRuleIsNormal() {
        XCTAssertEqual(StepRules.room(room, rules: [:], steps: .init()), .normal)
    }

    func testTheOldAusIsStumm() {
        XCTAssertEqual(StepRules.room(room, rules: ["override": [rule(room, notify: false)]], steps: .init()), .stumm)
    }

    func testASilentRoomRuleIsStummOnlyWithItsEntry() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)]]
        XCTAssertEqual(StepRules.room(room, rules: rules, steps: .init(rooms: [room])), .stumm)
        XCTAssertEqual(StepRules.room(room, rules: rules, steps: .init()), .normal, "Element's Mentions and keywords")
    }

    func testElementsRuleWithAlleBesideItIsNormal() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)], "underride": [rule(StepRules.alle(room), notify: true)]]
        XCTAssertEqual(StepRules.room(room, rules: rules, steps: .init()), .normal)
    }

    func testAlleAndTheOlderRoomRuleAreFolgen() {
        XCTAssertEqual(StepRules.room(room, rules: ["underride": [rule(StepRules.alle(room), notify: true)]], steps: .init()), .folgen)
        XCTAssertEqual(StepRules.room(room, rules: ["room": [rule(room, notify: true)]], steps: .init()), .folgen)
    }

    func testAnEntryWithoutItsRuleIsNormalAndStale() {
        XCTAssertEqual(StepRules.room(room, rules: [:], steps: .init(rooms: [room])), .normal)
        XCTAssertEqual(StepRules.staleRooms(rules: [:], steps: .init(rooms: [room])), [room], "C105")
    }

    // MARK: Reading a thread

    func testAThreadOfAMutedRoomIsStummThroughItUnlessLetBackIn() {
        let key = StepRules.key(room, root)
        let muted = StepRules.thread(room: room, root: root, roomStep: .stumm, hidden: [], rules: [:], steps: .init())
        XCTAssertEqual(muted.step, .stumm)
        XCTAssertTrue(muted.throughRoom)
        // Lifted: read like any thread (C111), by its rule and the hidden list.
        let follows = StepRules.thread(room: room, root: root, roomStep: .stumm, hidden: [], rules: ["underride": [threadRule(room, root)]],
                                       steps: .init(lifted: [key]))
        XCTAssertEqual(follows.step, .folgen)
        XCTAssertFalse(follows.throughRoom)
        let plain = StepRules.thread(room: room, root: root, roomStep: .stumm, hidden: [], rules: [:], steps: .init(lifted: [key]))
        XCTAssertEqual(plain.step, .normal)
        let hiddenSince = StepRules.thread(room: room, root: root, roomStep: .stumm, hidden: [key], rules: [:], steps: .init(lifted: [key]))
        XCTAssertEqual(hiddenSince.step, .stumm)
        XCTAssertFalse(hiddenSince.throughRoom)
    }

    func testHiddenIsStummEvenWithNotificationsOn() {
        let read = StepRules.thread(room: room, root: root, roomStep: .normal, hidden: [StepRules.key(room, root)],
                                    rules: ["underride": [threadRule(room, root)]], steps: .init())
        XCTAssertEqual(read.step, .stumm, "C104")
    }

    func testItsRuleWithNotifyIsFolgen() {
        let read = StepRules.thread(room: room, root: root, roomStep: .folgen, hidden: [], rules: ["underride": [threadRule(room, root)]], steps: .init())
        XCTAssertEqual(read.step, .folgen)
    }

    // MARK: Writing a room

    func testStummWritesTheEntryFirstThenTheRuleThenTheOldOnesGo() {
        let rules: StepRules.Rules = ["override": [rule(room, notify: false)],
                                      "underride": [rule(StepRules.alleThreads(room), notify: false), rule(StepRules.alle(room), notify: true)]]
        let change = StepRules.writeRoom(room, to: .stumm, rules: rules, steps: .init(), me: me)
        XCTAssertTrue(change.stepsFirst)
        XCTAssertEqual(change.steps?.rooms, [room])
        XCTAssertEqual(change.requests.first, .put(kind: "room", id: room, body: #"{"actions":[]}"#, after: nil))
        let after = apply(change.requests, to: rules)
        XCTAssertEqual(StepRules.room(room, rules: after, steps: change.steps!), .stumm)
        XCTAssertEqual(ids(after, "override"), [])
        XCTAssertEqual(ids(after, "underride"), [])
    }

    func testNormalLeavesElementsRuleAlone() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)]]
        XCTAssertEqual(StepRules.writeRoom(room, to: .normal, rules: rules, steps: .init(), me: me).requests, [])
        let fromStumm = StepRules.writeRoom(room, to: .normal, rules: rules, steps: .init(rooms: [room]), me: me)
        XCTAssertEqual(fromStumm.requests, [.delete(kind: "room", id: room)])
        XCTAssertEqual(fromStumm.steps?.rooms, [])
        XCTAssertFalse(fromStumm.stepsFirst, "the entry goes after the rule")
    }

    func testFolgenGoesBelowTheRoomsThreadRules() {
        let rules: StepRules.Rules = ["underride": [threadRule(room, "$eins"), threadRule(room, "$zwei")], "room": [rule(room, notify: false)]]
        let change = StepRules.writeRoom(room, to: .folgen, rules: rules, steps: .init(rooms: [room]), me: me)
        let after = apply(change.requests, to: rules)
        XCTAssertEqual(ids(after, "underride"), [StepRules.thread(room, "$eins"), StepRules.thread(room, "$zwei"),
                                                 StepRules.alleThreads(room), StepRules.alle(room)])
        XCTAssertEqual(ids(after, "room"), [])
        XCTAssertEqual(StepRules.room(room, rules: after, steps: change.steps!), .folgen)
    }

    func testMutingAgainLetsNothingBackIn() {
        let key = StepRules.key(room, root)
        let rules: StepRules.Rules = ["override": [rule(StepRules.liftedMe(room, root), notify: true), rule(StepRules.lifted(room, root), notify: true)],
                                      "room": [rule(room, notify: false)]]
        let change = StepRules.writeRoom(room, to: .stumm, rules: rules, steps: .init(rooms: [room], lifted: [key]), me: me)
        XCTAssertEqual(change.steps?.lifted, [])
        XCTAssertEqual(ids(apply(change.requests, to: rules), "override"), [])
    }

    // MARK: Writing a thread

    func testAThreadOnStummIsHiddenAndLosesItsRule() {
        let change = StepRules.writeThread(room: room, root: root, to: .stumm, roomStep: .normal,
                                           rules: ["underride": [threadRule(room, root)]], steps: .init(), me: me, mentionsOn: true)
        XCTAssertEqual(change.hidden, true)
        XCTAssertEqual(change.requests, [.delete(kind: "underride", id: StepRules.thread(room, root))])
    }

    func testAFollowedThreadInARoomSilencedInElementGetsTheTwoOverrides() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)]]
        let change = StepRules.writeThread(room: room, root: root, to: .folgen, roomStep: .normal, rules: rules, steps: .init(), me: me, mentionsOn: true)
        let after = apply(change.requests, to: rules)
        XCTAssertEqual(ids(after, "override"), [StepRules.liftedMe(room, root), StepRules.lifted(room, root)], "the mention rule on top")
        XCTAssertEqual(change.hidden, false)
    }

    func testLettingAThreadBackInToFolgenAndOutAgain() {
        let key = StepRules.key(room, root)
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)]]
        let lift = StepRules.writeThread(room: room, root: root, to: .folgen, roomStep: .stumm, rules: rules, steps: .init(rooms: [room]), me: me, mentionsOn: true)
        XCTAssertTrue(lift.stepsFirst)
        XCTAssertEqual(lift.steps?.lifted, [key])
        let lifted = apply(lift.requests, to: rules)
        XCTAssertEqual(ids(lifted, "override"), [StepRules.liftedMe(room, root), StepRules.lifted(room, root)])
        XCTAssertEqual(ids(lifted, "underride"), [StepRules.thread(room, root)])
        let back = StepRules.writeThread(room: room, root: root, to: .stumm, roomStep: .stumm, rules: lifted, steps: lift.steps!, me: me, mentionsOn: true)
        XCTAssertEqual(back.steps?.lifted, [])
        let after = apply(back.requests, to: lifted)
        XCTAssertEqual(ids(after, "override"), [])
        XCTAssertEqual(ids(after, "underride"), [StepRules.thread(room, root)], "its own step stays for later")
        XCTAssertNil(back.hidden)
    }

    func testTheMentionOverrideNamesMeAndHighlights() throws {
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(StepRules.liftedMeBody(room, root, me: me).utf8)) as? [String: Any])
        let conditions = try XCTUnwrap(body["conditions"] as? [[String: Any]])
        XCTAssertTrue(conditions.contains { $0["kind"] as? String == "event_property_contains" && $0["value"] as? String == me })
        XCTAssertTrue(((body["actions"] as? [Any]) ?? []).contains { ($0 as? [String: Any])?["set_tweak"] as? String == "highlight" })
    }

    // MARK: Every start

    func testAusBecomesStummNewBeforeOld() {
        let rules: StepRules.Rules = ["override": [rule(room, notify: false)]]
        let change = StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(), me: me, mentionsOn: true)
        XCTAssertTrue(change.stepsFirst)
        XCTAssertEqual(change.steps?.rooms, [room])
        XCTAssertEqual(change.requests, [.put(kind: "room", id: room, body: #"{"actions":[]}"#, after: nil), .delete(kind: "override", id: room)])
        let after = apply(change.requests, to: rules)
        XCTAssertEqual(StepRules.room(room, rules: after, steps: change.steps!), .stumm)
        XCTAssertEqual(StepRules.repairs(oneRooms: [room], rules: after, hidden: [], steps: change.steps!, me: me, mentionsOn: true), StepRules.Change(), "a second start")
    }

    func testAHiddenThreadWithNotificationsOnLosesThatRule() {
        let rules: StepRules.Rules = ["underride": [threadRule(room, "$weg"), threadRule(room, "$an")]]
        let change = StepRules.repairs(oneRooms: [room], rules: rules, hidden: [StepRules.key(room, "$weg")], steps: .init(), me: me, mentionsOn: true)
        XCTAssertEqual(change.requests, [.delete(kind: "underride", id: StepRules.thread(room, "$weg"))])
    }

    func testAlleAloneIsPutInOrderAndThenLeftAlone() {
        let rules: StepRules.Rules = ["underride": [rule(StepRules.alle(room), notify: true), threadRule(room, root)]]
        let change = StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(), me: me, mentionsOn: true)
        let after = apply(change.requests, to: rules)
        XCTAssertEqual(ids(after, "underride"), [StepRules.thread(room, root), StepRules.alleThreads(room), StepRules.alle(room)])
        XCTAssertEqual(StepRules.repairs(oneRooms: [room], rules: after, hidden: [], steps: .init(), me: me, mentionsOn: true).requests, [])
    }

    func testNothingElseOldIsTouched() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false), rule(blog, notify: false)]]
        XCTAssertEqual(StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(), me: me, mentionsOn: true), StepRules.Change())
    }

    func testAfterTheWayBackNothingIsRepaired() {
        let rules: StepRules.Rules = ["override": [rule(room, notify: false)]]
        XCTAssertEqual(StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(back: 1), me: me, mentionsOn: true), StepRules.Change())
    }

    func testAStartCutAfterAnyRequestIsFinishedByTheNext() {
        let rules: StepRules.Rules = ["override": [rule(room, notify: false)],
                                      "underride": [rule(StepRules.alle(blog), notify: true), threadRule(room, "$weg")]]
        let hidden: Set<String> = [StepRules.key(room, "$weg")]
        let whole = StepRules.repairs(oneRooms: [room, blog], rules: rules, hidden: hidden, steps: .init(), me: me, mentionsOn: true)
        let done = apply(whole.requests, to: rules)
        for cut in 0...whole.requests.count {
            let half = apply(Array(whole.requests.prefix(cut)), to: rules)
            let rest = StepRules.repairs(oneRooms: [room, blog], rules: half, hidden: hidden, steps: whole.steps ?? .init(), me: me, mentionsOn: true)
            let end = apply(rest.requests, to: half)
            for kind in ["override", "room", "underride"] { XCTAssertEqual(ids(end, kind), ids(done, kind), "cut \(cut), \(kind)") }
        }
    }

    // MARK: The two overrides at every start (contract 4.2)

    func testAFollowedThreadInElementsSilentRoomGetsItsOverridesAtTheStart() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)], "underride": [threadRule(room, root)]]
        let change = StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(), me: me, mentionsOn: true)
        let after = apply(change.requests, to: rules)
        XCTAssertEqual(ids(after, "override"), [StepRules.liftedMe(room, root), StepRules.lifted(room, root)])
        XCTAssertEqual(StepRules.repairs(oneRooms: [room], rules: after, hidden: [], steps: .init(), me: me, mentionsOn: true).requests, [],
                       "a second start")
    }

    func testAFollowedThreadOfARoomOnStummThatIsNotLiftedHasNoOverrides() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)], "underride": [threadRule(room, root)],
                                      "override": [rule(StepRules.liftedMe(room, root), notify: true), rule(StepRules.lifted(room, root), notify: true)]]
        let change = StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(rooms: [room]), me: me, mentionsOn: true)
        XCTAssertEqual(ids(apply(change.requests, to: rules), "override"), [])
    }

    func testAnUnfollowedThreadLosesItsOverrides() {
        // 1.1 or the web chat took the thread's notifications off: its overrides would still ring.
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)],
                                      "override": [rule(StepRules.liftedMe(room, root), notify: true), rule(StepRules.lifted(room, root), notify: true)]]
        let change = StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(), me: me, mentionsOn: true)
        XCTAssertEqual(ids(apply(change.requests, to: rules), "override"), [])
    }

    func testALiftedThreadHiddenSinceLeavesLiftedAndLosesItsOverrides() {
        let key = StepRules.key(room, root)
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)], "underride": [threadRule(room, root)],
                                      "override": [rule(StepRules.liftedMe(room, root), notify: true), rule(StepRules.lifted(room, root), notify: true)]]
        let change = StepRules.repairs(oneRooms: [room], rules: rules, hidden: [key], steps: .init(rooms: [room], lifted: [key]),
                                       me: me, mentionsOn: true)
        XCTAssertEqual(change.steps?.lifted, [])
        let after = apply(change.requests, to: rules)
        XCTAssertEqual(ids(after, "override"), [])
        XCTAssertEqual(ids(after, "underride"), [], "removal 2")
    }

    func testMentionsOffTakesTheMentionOverrideAndOnBringsItBack() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)], "underride": [threadRule(room, root)],
                                      "override": [rule(StepRules.liftedMe(room, root), notify: true), rule(StepRules.lifted(room, root), notify: true)]]
        let off = apply(StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(), me: me, mentionsOn: false).requests, to: rules)
        XCTAssertEqual(ids(off, "override"), [StepRules.lifted(room, root)], "C108")
        let on = apply(StepRules.repairs(oneRooms: [room], rules: off, hidden: [], steps: .init(), me: me, mentionsOn: true).requests, to: off)
        XCTAssertEqual(ids(on, "override"), [StepRules.liftedMe(room, root), StepRules.lifted(room, root)], "on top again")
    }

    func testFollowingWithMentionsOffWritesNoMentionOverride() {
        let rules: StepRules.Rules = ["room": [rule(room, notify: false)]]
        let change = StepRules.writeThread(room: room, root: root, to: .folgen, roomStep: .normal, rules: rules, steps: .init(), me: me, mentionsOn: false)
        XCTAssertEqual(ids(apply(change.requests, to: rules), "override"), [StepRules.lifted(room, root)])
    }

    // MARK: The entry

    func testTheEntryKeepsUnknownKeysAndWritesBackAlone() throws {
        let read = StepRules.StepsData(["v": 1, "rooms": ["!a": "stumm"], "lifted": ["!a|$b"], "later": ["x": 1]])
        XCTAssertEqual(read.rooms, ["!a"])
        XCTAssertEqual(read.lifted, ["!a|$b"])
        let body = try XCTUnwrap(JSONSerialization.jsonObject(with: read.body) as? [String: Any])
        XCTAssertEqual((body["later"] as? [String: Int])?["x"], 1)
        let back = try XCTUnwrap(JSONSerialization.jsonObject(with: StepRules.StepsData(back: 7).body) as? [String: Any])
        XCTAssertEqual(back["back"] as? Int, 7)
        XCTAssertNil(back["rooms"])
    }

    func testAStepChosenByHandEndsTheWayBack() {
        let change = StepRules.writeRoom(room, to: .stumm, rules: [:], steps: .init(back: 7), me: me)
        XCTAssertNil(change.steps?.back)
    }
}
