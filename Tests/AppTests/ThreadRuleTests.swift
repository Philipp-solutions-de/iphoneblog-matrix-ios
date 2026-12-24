import XCTest
@testable import iphoneblog

/// A thread's notifications (ios#418): the push rule the app and the web write
/// (chat-web#128), and reading it back.
final class ThreadRuleTests: XCTestCase {
    private let room = "!raum:iphoneblog.de"
    private let root = "$Wurzel-abc_123"

    private func rule(id: String? = nil, enabled: Bool = true, actions: [Any] = ["notify"],
                      room: String? = nil, root: String? = nil, relType: String = "m.thread") -> [String: Any] {
        var rule = NotificationPrefs.threadRule(roomID: room ?? self.room, rootEventID: root ?? self.root)
        var conditions = rule["conditions"] as! [[String: Any]]
        conditions = conditions.map { condition in
            var condition = condition
            if condition["key"] as? String == "content.m\\.relates_to.rel_type" { condition["pattern"] = relType }
            return condition
        }
        rule["conditions"] = conditions
        rule["rule_id"] = id ?? NotificationPrefs.threadRuleID(roomID: room ?? self.room, rootEventID: root ?? self.root)
        rule["enabled"] = enabled
        rule["actions"] = actions
        return rule
    }

    func testRuleID() {
        XCTAssertEqual(NotificationPrefs.threadRuleID(roomID: room, rootEventID: root),
                       "de.iphoneblog.thread.!raum:iphoneblog.de.$Wurzel-abc_123")
        XCTAssertEqual(NotificationPrefs.rulePath("underride", NotificationPrefs.threadRuleID(roomID: room, rootEventID: root)),
                       "/_matrix/client/v3/pushrules/global/underride/de.iphoneblog.thread.%21raum%3Aiphoneblog.de.%24Wurzel-abc_123")
    }

    func testConditionsAndActions() throws {
        let rule = NotificationPrefs.threadRule(roomID: room, rootEventID: root)
        let conditions = try XCTUnwrap(rule["conditions"] as? [[String: String]])
        XCTAssertEqual(conditions, [
            ["kind": "event_match", "key": "room_id", "pattern": room],
            ["kind": "event_match", "key": "content.m\\.relates_to.rel_type", "pattern": "m.thread"],
            ["kind": "event_match", "key": "content.m\\.relates_to.event_id", "pattern": root],
        ])
        let actions = try XCTUnwrap(rule["actions"] as? [Any])
        XCTAssertEqual(actions.first as? String, "notify")
        XCTAssertEqual(actions.last as? [String: String], ["set_tweak": "sound", "value": "default"])
        // The JSON the server gets: the dot escaped with one backslash.
        let json = try XCTUnwrap(String(data: JSONSerialization.data(withJSONObject: rule), encoding: .utf8))
        XCTAssertTrue(json.contains(#""content.m\\.relates_to.event_id""#), json)
    }

    func testReadBack() {
        let other = "!anderer:iphoneblog.de"
        let rules: [String: Any] = ["underride": [rule(), rule(room: other, root: "$zwei")]]
        XCTAssertEqual(NotificationPrefs.followedThreads(rules: rules), ["\(room)|\(root)", "\(other)|$zwei"])
    }

    func testOnlyOurEnabledNotifyingThreadUnderridesCount() {
        XCTAssertEqual(NotificationPrefs.followedThreads(rules: [:]), [])
        XCTAssertEqual(NotificationPrefs.followedThreads(rules: ["underride": [rule(enabled: false)]]), [])
        XCTAssertEqual(NotificationPrefs.followedThreads(rules: ["underride": [rule(actions: [])]]), [])
        XCTAssertEqual(NotificationPrefs.followedThreads(rules: ["underride": [rule(id: "de.iphoneblog.alle.\(room)")]]), [])
        XCTAssertEqual(NotificationPrefs.followedThreads(rules: ["underride": [rule(relType: "m.annotation")]]), [])
        XCTAssertEqual(NotificationPrefs.followedThreads(rules: ["override": [rule()]]), [], "only underrides (ios#418)")
    }

    /// The entry says what a tap does, with the matching bell; not known yet, it is neutral and
    /// greyed out (hub#197).
    func testTheEntrySaysWhatATapDoes() {
        XCTAssertEqual(ThreadNotifyButton.title(true), "Mitteilungen ausschalten")
        XCTAssertEqual(ThreadNotifyButton.symbol(true), "bell.slash")
        XCTAssertEqual(ThreadNotifyButton.title(false), "Mitteilungen einschalten")
        XCTAssertEqual(ThreadNotifyButton.symbol(false), "bell")
        XCTAssertEqual(ThreadNotifyButton.title(nil), "Mitteilungen für diesen Thread")
        XCTAssertEqual(ThreadNotifyButton.symbol(nil), "bell")
    }

    @MainActor
    func testTheStateIsUnknownUntilTheRulesAreRead() {
        XCTAssertNil(NotificationPrefs().isFollowing(roomID: room, rootEventID: root))
    }

    /// A choice counts until a read shows it, then what another device chose counts at once; one
    /// the server has not taken, or a read has missed, counts on, for a minute (hub#197).
    func testAChoiceCountsUntilAReadShowsIt() {
        let now = Date(timeIntervalSince1970: 1_000)
        func choice(_ on: Bool, taken: Bool = true, age: TimeInterval = 1) -> [String: NotificationPrefs.ThreadChoice] {
            ["a|1": .init(on: on, at: now.addingTimeInterval(-age), taken: taken)]
        }
        func kept(_ choices: [String: NotificationPrefs.ThreadChoice], read: Set<String>) -> Bool {
            !NotificationPrefs.pending(choices, read: read, now: now).isEmpty
        }
        XCTAssertFalse(kept(choice(true), read: ["a|1"]))
        XCTAssertFalse(kept(choice(false), read: []))
        XCTAssertTrue(kept(choice(true), read: []), "a read right after the change can miss it")
        XCTAssertTrue(kept(choice(false), read: ["a|1"]))
        XCTAssertTrue(kept(choice(true, taken: false), read: ["a|1"]), "the server has not answered yet")
        XCTAssertFalse(kept(choice(true, age: 61), read: []))
    }

    func testAChoiceCountsOverAStaleRead() {
        let read: Set<String> = ["a|1", "b|2"]
        XCTAssertEqual(NotificationPrefs.merge(followed: read, confirmed: ["a|1": false, "c|3": true]), ["b|2", "c|3"])
    }
}
