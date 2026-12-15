import XCTest
@testable import iphoneblog

/// "Mitteilungen für diesen Thread" (ios#418): the push rule the app and the web write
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

    func testAChoiceCountsOverAStaleRead() {
        let read: Set<String> = ["a|1", "b|2"]
        XCTAssertEqual(NotificationPrefs.merge(followed: read, confirmed: ["a|1": false, "c|3": true]), ["b|2", "c|3"])
    }
}
