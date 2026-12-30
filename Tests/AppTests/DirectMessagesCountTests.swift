#if DIRECT_MESSAGES
import IBChatKit
import XCTest
@testable import iphoneblog

/// What conversations of two add to "Für dich", its tab and the icon (hub#234, C115 to C126): the
/// three agree, and a conversation counts once.
@MainActor
final class DirectMessagesCountTests: XCTestCase {
    private typealias Note = MentionsModel.Mention
    private typealias Timeline = ReadPushCounts.Timeline
    private typealias Counts = ReadPushCounts.Counts

    private let talk = "!talk:x", one = "!one:x"

    private func note(_ n: Int, _ room: String, in root: String? = nil, names: Bool = false, unread: Bool = true) -> Note {
        Note(id: "$\(n)", roomID: room, place: .room(roomID: room, name: nil), senderID: "@rico:x", senderName: "Rico", body: "Text \(n)",
             date: Date(timeIntervalSince1970: Double(n)), threadRoot: root, unread: unread, highlight: names)
    }

    private struct Shown { let rows: [ForYouModel.Conversation]; let tab: Int; let counted: [Timeline: Int] }

    private func shown(_ step: ChatStep, _ notes: [Note], server: Counts, highlights: Counts = Counts(), blocked: Set<String> = []) -> Shown {
        let steps = ForYouSteps(settings: .init(rooms: [talk: step, one: .followed]), rooms: [one], blog: nil, conversations: [talk], blocked: blocked)
        let listed = steps.listed(notes), counts = steps.counts(server, highlights: highlights)
        let counted = ForYouBadge.perTimeline(server: counts, notifications: listed)
        let rows = ForYouModel.conversations(listed, threads: [], names: [:], me: "@me:x", counted: counted, roomNames: [talk: "Rico, ich"],
                                             partners: [talk: .init(id: "@rico:x", name: "Rico")])
        return Shown(rows: rows, tab: ForYouBadge.count(server: counts, notifications: listed), counted: counted)
    }

    private func assertAgree(_ shown: Shown, _ count: Int, _ words: String, line: UInt = #line) {
        XCTAssertEqual(shown.tab, count, "tab and icon, \(words)", line: line)
        XCTAssertEqual(shown.rows.reduce(0) { $0 + $1.unread }, count, "rows in Neu, \(words)", line: line)
    }

    func testEveryMessageCountsAndTheConversationIsOneRow() {
        let shown = shown(.followed, [note(1, talk), note(2, talk, names: true), note(3, one)], server: Counts(rooms: [talk: 2, one: 1]))
        assertAgree(shown, 3, "two there and one in #one")
        let row = shown.rows.first { $0.roomID == talk }
        XCTAssertEqual(shown.rows.filter { $0.roomID == talk }.count, 1)
        XCTAssertEqual(row?.topic, "Rico")
        XCTAssertEqual(row?.reason, .direct, "also when a message names me")
        XCTAssertEqual(row?.latest?.text, "Text 2")
        XCTAssertEqual(row?.open, .room(talk))
        // The number on its row in "Gespräche" repeats this one.
        XCTAssertEqual(shown.counted[Timeline(roomID: talk, root: nil)], 2)
    }

    /// A day later the server's list has dropped the entry; its count has not (C122).
    func testTheRowStaysWithoutAnEntry() {
        let shown = shown(.followed, [], server: Counts(rooms: [talk: 2, one: 0]))
        assertAgree(shown, 2, "no entries")
        XCTAssertEqual(shown.rows.first?.topic, "Rico", "the person, not the room")
        XCTAssertEqual(shown.rows.first?.open, .room(talk))
    }

    /// Element can still send a reply in a thread there: a message like any other.
    func testAReplyInAThreadIsPartOfTheConversation() {
        let server = Counts(rooms: [talk: 1, one: 0], threads: [Timeline(roomID: talk, root: "$t"): 2])
        let shown = shown(.followed, [note(1, talk)], server: server)
        assertAgree(shown, 3, "one message and two replies")
        XCTAssertEqual(shown.rows.count, 1)
    }

    /// On Stumm not even being named comes through (C124).
    func testMutedShowsNothingAtAll() {
        let notes = [note(1, talk), note(2, talk, names: true), note(3, one, names: true)]
        let shown = shown(.muted, notes, server: Counts(rooms: [talk: 2, one: 1]), highlights: Counts(rooms: [talk: 1, one: 1]))
        assertAgree(shown, 1, "only #one")
        XCTAssertNil(shown.rows.first { $0.roomID == talk })
    }

    /// Its other one is blocked: the marks go, on Folgen too, and also what the list has dropped (C122, C127).
    func testABlockTakesTheMarksAway() {
        for notes in [[note(1, talk), note(2, talk, names: true), note(3, one)], [note(3, one)]] {
            let shown = shown(.followed, notes, server: Counts(rooms: [talk: 2, one: 1]), blocked: [talk])
            assertAgree(shown, 1, "only #one")
            XCTAssertNil(shown.rows.first { $0.roomID == talk })
        }
    }

    /// What the icon leaves out of a push's number (ios#624): a blocked person's, a thread's reply included.
    func testWhatTheServerStillCountsAfterABlock() {
        let server = Counts(rooms: [talk: 2, one: 1], threads: [Timeline(roomID: talk, root: "$t"): 1, Timeline(roomID: one, root: "$u"): 4])
        func steps(_ blocked: Set<String>) -> ForYouSteps { .init(settings: .init(), rooms: [one], blog: nil, conversations: [talk], blocked: blocked) }
        XCTAssertEqual(steps([talk]).blockedUnread(server), 3)
        XCTAssertEqual(steps([]).blockedUnread(server), 0)
    }

    func testReadGoesDownEverywhere() {
        let shown = shown(.followed, [note(1, talk, unread: false)], server: Counts(rooms: [talk: 1, one: 0]))
        assertAgree(shown, 0, "read, and the server's count is older")
        XCTAssertEqual(shown.counted[Timeline(roomID: talk, root: nil)], 0)
    }

    /// Off, a direct room counts as it did before.
    func testWithoutConversationsNothingChanges() {
        let notes = [note(1, talk), note(2, talk, in: "$t")]
        let server = Counts(rooms: [talk: 1, one: 0], threads: [Timeline(roomID: talk, root: "$t"): 1])
        let steps = ForYouSteps(settings: .init(), rooms: [one], blog: nil)
        XCTAssertEqual(steps.counts(server, highlights: Counts()), server)
        XCTAssertEqual(steps.listed(notes), notes)
    }

    // MARK: Receipts

    /// Nobody sees in Element when a conversation was read, and one receipt reads all of it.
    func testReceiptsInAConversationArePrivate() throws {
        let receipts = MentionsModel.receipts(for: [note(1, talk), note(2, one)], isConversation: { $0 == self.talk })
        let hers = try XCTUnwrap(receipts.first { $0.roomID == talk }), ours = try XCTUnwrap(receipts.first { $0.roomID == one })
        XCTAssertTrue(hers.path.contains("/receipt/m.read.private/"), hers.path)
        XCTAssertEqual(String(decoding: hers.body, as: UTF8.self), "{}")
        XCTAssertTrue(ours.path.contains("/receipt/m.read/"), ours.path)
    }

    // MARK: The push

    func testTheYesReadsAsASentence() {
        XCTAssertEqual(PushText.body(ofContent: ["msgtype": "m.emote", "body": "hat deine Anfrage angenommen."]), "Hat deine Anfrage angenommen.")
        XCTAssertEqual(PushText.body(ofContent: ["msgtype": "m.emote", "body": "winkt"]), "* winkt")
    }

    /// This phone's switch for what the reader follows leaves conversations alone.
    func testThePhonesSwitchDoesNotSilenceConversations() {
        let before = (SharedStorage.reportsFollowed, SharedStorage.conversations)
        defer { (SharedStorage.reportsFollowed, SharedStorage.conversations) = before }
        SharedStorage.conversations = [talk]
        SharedStorage.reportsFollowed = false
        XCTAssertTrue(SharedStorage.reportsFollowed(in: talk))
        XCTAssertFalse(SharedStorage.reportsFollowed(in: one))
        SharedStorage.reportsFollowed = true
        XCTAssertTrue(SharedStorage.reportsFollowed(in: one))
    }

    // MARK: Read conversations stay (ios#686)

    private let now = Date(timeIntervalSince1970: 100 * 24 * 3600)

    private func rows(_ notes: [Note], talkAt date: Date, counted: [Timeline: Int]?) -> [ForYouModel.Conversation] {
        let rico = ForYouModel.Conversation.Person(id: "@rico:x", name: "Rico")
        return ForYouModel.conversations(notes, threads: [], names: [:], me: "@me:x", counted: counted, partners: [talk: rico],
                                         talks: [talk: .init(partner: rico, line: "Du: Bis dann", date: date)], now: now)
    }

    private func counts(_ here: Int?) -> [Timeline: Int] {
        [Timeline(roomID: one, root: nil): 0].merging(here.map { [Timeline(roomID: talk, root: nil): $0] } ?? [:]) { $1 }
    }

    func testAReadConversationHasARowWithoutAnEntry() {
        let rows = rows([], talkAt: now - 60, counted: counts(0))
        XCTAssertEqual(rows.map(\.roomID), [talk])
        XCTAssertEqual(rows.first?.unread, 0)
        XCTAssertEqual(rows.first?.uncovered, 0, "\"Alle gelesen\" has nothing to read there")
        XCTAssertEqual(rows.first?.latest?.text, "Du: Bis dann")
        XCTAssertEqual(rows.first?.open, .room(talk))
    }

    /// The same row before and after the server drops the entry.
    func testAReadEntryAndTheListGiveOneRow() {
        let listed = rows([note(1, talk, unread: false)], talkAt: now - 60, counted: counts(0))
        XCTAssertEqual(listed, rows([], talkAt: now - 60, counted: counts(0)))
        XCTAssertEqual(listed.count, 1)
    }

    func testAnUnreadConversationKeepsItsEntry() {
        let rows = rows([note(1, talk)], talkAt: now - 60, counted: counts(1))
        XCTAssertEqual(rows.map(\.unread), [1])
        XCTAssertEqual(rows.first?.latest?.text, "Text 1")
    }

    func testThirtyDaysAndNoLonger() {
        let days = 24 * 3600.0
        XCTAssertEqual(rows([], talkAt: now - 30 * days, counted: counts(0)).count, 1)
        XCTAssertEqual(rows([], talkAt: now - 30 * days - 1, counted: counts(0)).count, 0)
    }

    /// Nothing before the counts: it could be unread. Nothing for a conversation that was left.
    func testNoRowWithoutACount() {
        XCTAssertEqual(rows([], talkAt: now - 60, counted: nil).count, 0)
        XCTAssertEqual(rows([], talkAt: now - 60, counted: counts(nil)).count, 0)
    }

    /// Among the others by its newest message.
    func testItStandsByItsTime() {
        let earlier = Note(id: "$e", roomID: one, place: .room(roomID: one, name: nil), senderID: "@rico:x", senderName: "Rico", body: "Früher",
                           date: now - 120, threadRoot: nil, unread: false, highlight: true)
        XCTAssertEqual(rows([earlier], talkAt: now - 60, counted: counts(0)).map(\.roomID), [talk, one])
        XCTAssertEqual(rows([earlier], talkAt: now - 180, counted: counts(0)).map(\.roomID), [one, talk])
    }

    func testMutedBlockedAndNotYetKnownShowNoRead() {
        func shows(_ settings: ChatSteps.Settings?, blocked: Set<String> = []) -> Bool {
            ForYouSteps(settings: settings, rooms: [one], blog: nil, conversations: [talk], blocked: blocked).shows(conversation: talk)
        }
        XCTAssertTrue(shows(.init()))
        XCTAssertFalse(shows(.init(rooms: [talk: .muted])))
        XCTAssertFalse(shows(.init(), blocked: [talk]))
        XCTAssertFalse(shows(nil))
    }
}

/// Folgen and Stumm in a conversation (hub#234): one rule, which nothing else here touches.
final class ConversationStepRulesTests: StepRulesTestCase {
    private let talk = "!talk:iphoneblog.de"

    func testStummIsAnOverrideWithoutActionsAndFolgenTakesItAway() throws {
        let change = StepRules.writeConversation(talk, muted: true, rules: [:])
        guard case .put("override", talk, let body, nil)? = change.requests.first, change.requests.count == 1 else {
            return XCTFail("\(change)")
        }
        let rule = try XCTUnwrap(try JSONSerialization.jsonObject(with: Data(body.utf8)) as? [String: Any])
        XCTAssertEqual((rule["actions"] as? [Any])?.count, 0)
        XCTAssertEqual((rule["conditions"] as? [[String: String]])?.first?["pattern"], talk)
        XCTAssertNil(change.steps, "de.iphoneblog.steps knows only #one's rooms")
        let muted = apply(change.requests, to: [:])
        XCTAssertTrue(StepRules.isMutedConversation(talk, rules: muted))
        XCTAssertEqual(StepRules.writeConversation(talk, muted: true, rules: muted), StepRules.Change())
        let back = apply(StepRules.writeConversation(talk, muted: false, rules: muted).requests, to: muted)
        XCTAssertFalse(StepRules.isMutedConversation(talk, rules: back))
        XCTAssertEqual(ids(back, "override"), [])
    }

    /// The repair of an older version's "Aus" and the way back are for #one's rooms alone.
    func testRepairsAndTheWayBackLeaveAConversationMuted() {
        let muted: StepRules.Rules = ["override": [rule(talk, notify: false), rule(room, notify: false)]]
        let repaired = apply(StepRules.repairs(oneRooms: [room], rules: muted, hidden: [], steps: .init(), me: me, mentionsOn: true).requests, to: muted)
        XCTAssertEqual(ids(repaired, "override"), [talk])
        XCTAssertEqual(StepRules.staleRooms(rules: repaired, steps: .init(rooms: [room])), [])
        let back = apply(StepsMigration.wayBack(backup: [:], now: repaired, rooms: [room, blog]), to: repaired)
        XCTAssertTrue(ids(back, "override").contains(talk))
    }
}
#endif
