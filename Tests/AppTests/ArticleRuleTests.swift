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

/// "Neue Artikel" off is silent (hub#279): an announced article mentions the whole room, and Matrix's
/// default rule for that rang once the article's rule was gone.
@MainActor
final class ArticleSilenceTests: StepRulesTestCase {
    private let article = NotificationPrefs.articleRuleID, silence = NotificationPrefs.articleSilenceID
    private let roomMention: [String: Any] = ["rule_id": ".m.rule.is_room_mention", "enabled": true,
                                              "actions": ["notify", ["set_tweak": "highlight"]],
                                              "conditions": [["kind": "event_property_is", "key": #"content.m\.mentions.room"#, "value": true]]]

    /// Whether a post that mentions the room rings: the first override that takes it, the account's
    /// own before the server's.
    private func rings(_ rules: StepRules.Rules, article title: String? = "Ein Artikel") -> Bool {
        let post: [String: Any?] = ["room_id": blog, #"content.de\.iphoneblog\.article.title"#: title, #"content.m\.mentions.room"#: true]
        let hit = (StepRules.list(rules, "override") + [roomMention]).first { rule in
            ((rule["conditions"] as? [[String: Any]]) ?? []).allSatisfy { condition in
                guard let key = condition["key"] as? String, let value = post[key] ?? nil else { return false }
                return condition["pattern"] as? String == "*" || NotificationPrefs.sameJSON(value, condition["pattern"] ?? condition["value"])
            }
        }
        return hit.map(StepRules.notifies) ?? false
    }

    private func started(_ rules: StepRules.Rules) -> StepRules.Rules {
        apply([NotificationPrefs.articleSilence(blogRoomID: blog, rules: rules)].compactMap { $0 }, to: rules)
    }

    private func on(_ rules: StepRules.Rules) -> StepRules.Rules {
        apply([.put(kind: "override", id: article, body: StepRules.json(NotificationPrefs.articleRule(blogRoomID: blog)), after: nil)], to: rules)
    }

    private func off(_ rules: StepRules.Rules) -> StepRules.Rules { apply([.delete(kind: "override", id: article)], to: rules) }

    func testOffIsSilentAndOnRings() {
        XCTAssertTrue(rings(off(on([:]))), "the fault: the default rule for the whole room")
        var rules = started(on([:]))
        XCTAssertEqual(ids(rules, "override"), [article, silence], "below the article's rule, which decides while it is there")
        XCTAssertTrue(rings(rules))
        rules = off(rules)
        XCTAssertFalse(rings(rules))
        XCTAssertTrue(rings(rules, article: nil), "\"@alle\" from a person still rings")
        XCTAssertTrue(rings(on(rules)), "on again")
    }

    func testSwitchedOffBeforeTheUpdateIsSilentAfterTheStart() {
        let rules = started(off(on([:])))
        XCTAssertFalse(rings(rules))
        XCTAssertNil(NotificationPrefs.articleSilence(blogRoomID: blog, rules: rules), "once")
    }
}
