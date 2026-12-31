import IBChatKit
import XCTest
@testable import iphoneblog

/// A followed article discussion rings (ios#567). The Blog room has a silent `room` rule of the app's
/// own, and Matrix looks at it before the followed thread's underride: only the two overrides get
/// the discussion past it.
@MainActor
final class BlogFollowTests: StepRulesTestCase {
    private var silenced: StepRules.Rules { ["room": [rule(blog, notify: false)]] }

    /// As the web chat and older versions write it: the thread's underride and nothing else.
    private var followed: [String: Any] { threadRule(blog, root) }

    /// What the account's own rules say to a comment, kind by kind and from the top, as the server
    /// does; the server's own rule for a mention comes after the overrides.
    private func says(_ rules: StepRules.Rules, root: String, namesMe: Bool = false) -> (rings: Bool, highlight: Bool) {
        let comment = ["room_id": blog, "content.m\\.relates_to.rel_type": "m.thread", "content.m\\.relates_to.event_id": root]
        func matches(_ rule: [String: Any]) -> Bool {
            ((rule["conditions"] as? [[String: Any]]) ?? []).allSatisfy { condition in
                guard let key = condition["key"] as? String else { return false }
                switch condition["kind"] as? String {
                case "event_match": return comment[key] == condition["pattern"] as? String
                case "event_property_contains": return namesMe && condition["value"] as? String == me
                default: return false
                }
            }
        }
        func answer(_ rule: [String: Any]) -> (Bool, Bool) {
            (StepRules.notifies(rule), MentionsModel.isHighlight(rule["actions"] as? [Any] ?? []))
        }
        if let hit = StepRules.list(rules, "override").first(where: matches) { return answer(hit) }
        if namesMe { return (true, true) }
        if let hit = StepRules.list(rules, "room").first(where: { StepRules.id($0) == blog }) { return answer(hit) }
        if let hit = StepRules.list(rules, "underride").first(where: matches) { return answer(hit) }
        return (false, false)
    }

    /// A start's or a choice's requests, on these rules.
    private func repaired(_ rules: StepRules.Rules, mentionsOn: Bool = true) -> StepRules.Rules {
        apply(StepRules.repairs(oneRooms: [room], rules: rules, hidden: [], steps: .init(), me: me, mentionsOn: mentionsOn).requests, to: rules)
    }

    // MARK: Following

    func testTheThreadsRuleAloneIsSilentInTheBlogRoom() {
        var rules = silenced
        rules["underride"] = [followed]
        XCTAssertFalse(says(rules, root: root).rings, "the room's rule comes first")
        XCTAssertTrue(says(rules, root: root, namesMe: true).rings)
    }

    func testFolgenOnADiscussionRings() {
        let change = StepRules.writeThread(room: blog, root: root, to: .folgen, roomStep: .normal, rules: silenced, steps: .init(), me: me, mentionsOn: true)
        let rules = apply(change.requests, to: silenced)
        XCTAssertTrue(says(rules, root: root).rings)
        XCTAssertFalse(says(rules, root: root).highlight)
        XCTAssertTrue(says(rules, root: root, namesMe: true).highlight, "a mention keeps its highlight")
        XCTAssertFalse(says(rules, root: "$andere").rings, "the other discussions stay quiet")
        XCTAssertNil(change.steps, "the Blog room has no step, so nothing is let back in")

        let off = StepRules.writeThread(room: blog, root: root, to: .normal, roomStep: .normal, rules: rules, steps: .init(), me: me, mentionsOn: true)
        let after = apply(off.requests, to: rules)
        XCTAssertFalse(says(after, root: root).rings)
        XCTAssertEqual(ids(after, "override"), [])
        XCTAssertEqual(ids(after, "room"), [blog])
    }

    func testADiscussionFollowedOnTheWebRingsAfterTheStart() {
        var rules = silenced
        rules["underride"] = [followed]
        let after = repaired(rules)
        XCTAssertTrue(says(after, root: root).rings)
        XCTAssertTrue(says(after, root: root, namesMe: true).highlight)
        XCTAssertTrue(says(repaired(rules, mentionsOn: false), root: root).rings, "without \"Erwähnungen und Antworten\" too")
    }

    // MARK: The Blog room's silence

    /// Followed on the web before the app came: the silence is one rule more, and none goes.
    func testTheFirstSilenceKeepsWhatIsFollowed() throws {
        // The app's own rule: it names the room too, but takes only an announced article, no comment.
        var article = NotificationPrefs.articleRule(blogRoomID: blog)
        article["rule_id"] = NotificationPrefs.articleRuleID
        article["enabled"] = true
        let before: StepRules.Rules = ["override": [article], "underride": [followed]]
        XCTAssertTrue(says(before, root: root).rings)
        let silence = try XCTUnwrap(StepRules.silenceBlog(blog, rules: before))
        XCTAssertEqual(silence, .put(kind: "room", id: blog, body: StepRules.silent, after: nil))
        let rules = apply([silence], to: before)
        XCTAssertEqual(ids(rules, "override"), [NotificationPrefs.articleRuleID])
        XCTAssertEqual(ids(rules, "underride"), [StepRules.thread(blog, root)])
        XCTAssertFalse(says(rules, root: "$andere").rings)

        let after = repaired(rules)
        XCTAssertTrue(says(after, root: root).rings)
        XCTAssertEqual(StepRules.repairs(oneRooms: [room], rules: after, hidden: [], steps: .init(), me: me, mentionsOn: true).requests, [],
                       "the next start changes nothing")
    }

    func testARoomWithARuleOfItsOwnIsLeftAlone() {
        XCTAssertNil(StepRules.silenceBlog(blog, rules: silenced))
        XCTAssertNil(StepRules.silenceBlog(blog, rules: ["room": [rule(blog, notify: true)]]), "\"Alle\", chosen elsewhere")
        XCTAssertNil(StepRules.silenceBlog(blog, rules: ["override": [rule(blog, notify: false)]]), "off, chosen elsewhere")
        XCTAssertNotNil(StepRules.silenceBlog(blog, rules: ["room": [rule(room, notify: false)]]), "another room's rule")
    }

    // MARK: The app's start

    func testTheStartGivesADiscussionFollowedOnTheWebItsOverrides() async throws {
        StepsKept.forget(userID: me)
        defer { StepsKept.forget(userID: me) }
        var rules = silenced
        rules["underride"] = [followed]
        let server = StepsWriterTests.Server(rules: rules), steps = ChatSteps(), model = StepsModel(steps: steps)
        let writer = StepsWriter(api: { [unowned self] method, path, body in
            try await server.call(method, path, body) { server.rules = self.apply([$0], to: server.rules) }
        }, userID: me, hidden: .init(set: { _, _, _ in true }), build: "test", now: { Date(timeIntervalSince1970: 1) })
        let rooms = [room], blog = blog
        model.attach(host: .init(userID: me, oneRooms: { rooms }, blogRoomID: { blog }, hidden: { [] }, reloadHidden: {}), writer: writer)
        defer { model.detach() }
        for _ in 0..<500 where steps.settings == nil { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertEqual(steps.settings?.thread(roomID: blog, root: root).step, .followed)
        XCTAssertEqual(ids(server.rules, "override"), [StepRules.liftedMe(blog, root), StepRules.lifted(blog, root)], "the mention's on top")
        XCTAssertTrue(says(server.rules, root: root).rings)
    }
}
