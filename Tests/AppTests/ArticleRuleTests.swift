import XCTest
@testable import iphoneblog

/// "Neue Artikel" rings only for an article the bot announced (ios#483): an older article's thread,
/// made when someone opens its discussion, rang as new on 2026-12-19.
final class ArticleRuleTests: XCTestCase {
    private let blog = "!blog:iphoneblog.de"

    private func conditions(_ rule: [String: Any]) -> [[String: Any]] {
        (rule["conditions"] as? [[String: Any]]) ?? []
    }

    func testTheRuleNeedsTheRoomMention() throws {
        let rule = NotificationPrefs.articleRule(blogRoomID: blog)
        let mention = try XCTUnwrap(conditions(rule).first { ($0["kind"] as? String) == "event_property_is" })
        XCTAssertEqual(mention["key"] as? String, #"content.m\.mentions.room"#)
        XCTAssertEqual(mention["value"] as? Bool, true)
        XCTAssertTrue(conditions(rule).contains { ($0["key"] as? String) == "room_id" && ($0["pattern"] as? String) == blog })
        XCTAssertTrue(conditions(rule).contains { ($0["key"] as? String) == #"content.de\.iphoneblog\.article.title"# })
        XCTAssertEqual((rule["actions"] as? [Any])?.first as? String, "notify", "an announced article still rings")
    }

    func testTheRuleAsJSONIsWhatChatWebWrites() throws {
        let data = try JSONSerialization.data(withJSONObject: NotificationPrefs.articleRule(blogRoomID: blog), options: .sortedKeys)
        let json = String(decoding: data, as: UTF8.self)
        XCTAssertTrue(json.contains(#"{"key":"content.m\\.mentions.room","kind":"event_property_is","value":true}"#), json)
    }

    private func oldRule(_ room: String, enabled: Bool? = nil) -> [String: Any] {
        var rule: [String: Any] = ["rule_id": NotificationPrefs.articleRuleID,
                                   "actions": ["notify", ["set_tweak": "sound", "value": "default"]],
                                   "conditions": [["kind": "event_match", "key": "room_id", "pattern": room],
                                                  ["kind": "event_match", "key": #"content.de\.iphoneblog\.article.title"#, "pattern": "*"]]]
        if let enabled { rule["enabled"] = enabled }
        return rule
    }

    /// As the server lists rules: JSON, so `true` is Foundation's boolean.
    private func asServer(_ rules: [String: Any]) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: JSONSerialization.data(withJSONObject: rules)) as? [String: Any])
    }

    func testAnOldRuleThatIsOnIsRewrittenForItsOwnRoom() throws {
        let rewrite = NotificationPrefs.articleRuleToRewrite(rules: try asServer(["override": [oldRule(blog)]]))
        XCTAssertEqual(rewrite.map(conditions)?.count, 3)
        XCTAssertTrue(NotificationPrefs.sameJSON(rewrite.map(conditions)?.first?["pattern"], blog))
        let other = NotificationPrefs.articleRuleToRewrite(rules: try asServer(["override": [oldRule("!other:iphoneblog.de", enabled: true)]]))
        XCTAssertEqual(other.map(conditions)?.first?["pattern"] as? String, "!other:iphoneblog.de", "the room the rule names")
    }

    func testTodaysRuleIsLeftAlone() throws {
        var today = NotificationPrefs.articleRule(blogRoomID: blog)
        today["rule_id"] = NotificationPrefs.articleRuleID
        today["enabled"] = true
        XCTAssertNil(NotificationPrefs.articleRuleToRewrite(rules: try asServer(["override": [today]])))
    }

    func testARuleThatIsOffAbsentOrRoomlessIsLeftAlone() throws {
        XCTAssertNil(NotificationPrefs.articleRuleToRewrite(rules: try asServer(["override": [oldRule(blog, enabled: false)]])))
        XCTAssertNil(NotificationPrefs.articleRuleToRewrite(rules: try asServer(["override": [["rule_id": ".m.rule.master"]]])))
        XCTAssertNil(NotificationPrefs.articleRuleToRewrite(rules: [:]))
        var roomless = oldRule(blog)
        roomless["conditions"] = [["kind": "event_match", "key": #"content.de\.iphoneblog\.article.title"#, "pattern": "*"]]
        XCTAssertNil(NotificationPrefs.articleRuleToRewrite(rules: try asServer(["override": [roomless]])))
    }

    func testAStringTrueIsNotTheCondition() throws {
        var rule = NotificationPrefs.articleRule(blogRoomID: blog)
        var conds = conditions(rule)
        conds[2]["value"] = "true"
        rule["conditions"] = conds
        rule["rule_id"] = NotificationPrefs.articleRuleID
        XCTAssertNotNil(NotificationPrefs.articleRuleToRewrite(rules: try asServer(["override": [rule]])))
        XCTAssertFalse(NotificationPrefs.sameJSON(NSNumber(value: 1), true))
        XCTAssertTrue(NotificationPrefs.sameJSON(true, try asServer(["v": true])["v"]))
    }
}
