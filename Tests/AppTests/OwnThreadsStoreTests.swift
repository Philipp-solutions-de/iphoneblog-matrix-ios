// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import XCTest
@testable import iphoneblog

/// #two's threads data (App/Sources/OwnChat/Threads): the same threads, order, unread state and
/// storage as tab "one"'s list, without ChatKit.
@MainActor
final class OwnThreadsStoreTests: XCTestCase {
    private let me = "@alex:iphoneblog.de"
    private var defaults: UserDefaults!
    private var suite: String!

    override func setUp() {
        suite = "own-threads-tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    private func event(_ id: String, _ sender: String, at seconds: TimeInterval, _ text: String = "Text") -> OwnThreadSource.Event {
        .init(eventID: id, senderID: sender, senderName: sender == me ? "Alex" : "Bea", isOwn: sender == me,
              time: Date(timeIntervalSince1970: seconds), preview: OwnThreadPreview(text: text, mentions: []))
    }

    private func source(_ room: String = "!a:x", root: OwnThreadSource.Event, latest: OwnThreadSource.Event? = nil,
                        replies: Int = 1, direct: Bool = false) -> OwnThreadSource {
        .init(roomID: room, roomName: "allgemein", isDirect: direct, root: root, latest: latest, replies: replies)
    }

    // MARK: Which threads, in which order

    func testYoursIfStartedLatestOrParticipatedNewestFirst() {
        let bea = "@bea:iphoneblog.de"
        let sources = [
            source(root: event("$started", me, at: 100), latest: event("$r1", bea, at: 300)),
            source(root: event("$latest", bea, at: 50), latest: event("$r2", me, at: 400)),
            source(root: event("$wrote", bea, at: 60), latest: event("$r3", bea, at: 200)),
            source(root: event("$other", bea, at: 70), latest: event("$r4", bea, at: 500)),
            source(root: event("$dm", me, at: 80), latest: event("$r5", bea, at: 600), direct: true),
        ]
        let entries = OwnThreadsStore.entries(from: sources, participated: ["!a:x": ["$wrote"]])
        XCTAssertEqual(entries.map(\.rootEventID), ["$latest", "$started", "$wrote"])
    }

    func testRootWithoutRepliesCountsFromTheRootAndIsOwn() {
        let entry = OwnThreadsStore.entries(from: [source(root: event("$r", me, at: 42), replies: 0)], participated: [:])[0]
        XCTAssertEqual(entry.lastActivity, Date(timeIntervalSince1970: 42))
        XCTAssertTrue(entry.latestIsOwn)
        XCTAssertNil(entry.latestSenderID)
    }

    func testArticleRootReadsAsItsTitle() {
        let entries = OwnThreadsStore.entries(from: [source(root: event("$a", me, at: 1, "https://www.iphoneblog.de/x"))],
                                              participated: [:], articleTitles: ["$a": "iOS 27 ist da"])
        XCTAssertEqual(entries[0].root.text, "iOS 27 ist da")
        let untitled = OwnThreadsStore.entries(from: [source(root: event("$a", me, at: 1, "Hallo"))], participated: [:],
                                               articleTitles: ["$a": ""])
        XCTAssertEqual(untitled[0].root.text, "Hallo")
    }

    // MARK: Unread and seen

    func testUnreadUntilSeenAndNeverForOwnLatestReply() {
        let store = OwnThreadsStore(client: nil, ownUserID: me, defaults: defaults)
        let bea = "@bea:iphoneblog.de"
        store.apply([source(root: event("$news", me, at: 100), latest: event("$r", bea, at: 1_000)),
                     source(root: event("$mine", me, at: 100), latest: event("$m", me, at: 2_000)),
                     source(root: event("$none", me, at: 3_000), replies: 0)],
                    participated: [:])
        XCTAssertEqual(store.involved.map(\.rootEventID), ["$none", "$mine", "$news"])
        XCTAssertEqual(store.involved.map(\.isUnread), [false, false, true])
        XCTAssertEqual(store.unreadCount, 1)

        store.markSeen(roomID: "!a:x", rootEventID: "$news")
        XCTAssertEqual(store.unreadCount, 0)
        XCTAssertFalse(store.involved[2].isUnread)

        // A newer reply after the visit is news again.
        store.apply([source(root: event("$news", me, at: 100), latest: event("$r2", bea, at: Date.now.timeIntervalSince1970 + 60))],
                    participated: [:])
        XCTAssertEqual(store.unreadCount, 1)
    }

    func testSeenStateUsesTabOnesKeyAndFormat() {
        // Tab "one" (ChatThreadSeen) writes "chatkit.threadSeen": [roomID|root: seconds since 1970].
        XCTAssertEqual(OwnThreadSeen.storageKey, "chatkit.threadSeen")
        defaults.set(["!a:x|$t": 500.0], forKey: "chatkit.threadSeen")
        let seen = OwnThreadSeen(defaults: defaults)
        XCTAssertFalse(seen.isUnread(key: "!a:x|$t", lastActivity: Date(timeIntervalSince1970: 400)))
        XCTAssertTrue(seen.isUnread(key: "!a:x|$t", lastActivity: Date(timeIntervalSince1970: 600)))
        XCTAssertTrue(seen.isUnread(key: "!a:x|$never", lastActivity: Date(timeIntervalSince1970: 1)))

        seen.markSeen(roomID: "!b:x", rootEventID: "$u", at: Date(timeIntervalSince1970: 700))
        let stored = defaults.dictionary(forKey: "chatkit.threadSeen") as? [String: Double]
        XCTAssertEqual(stored, ["!a:x|$t": 500, "!b:x|$u": 700])
    }

    // MARK: Counts

    func testReplyCountPrefersTheServerAndNeverUndercountsRepliers() {
        XCTAssertEqual(OwnThreadsStore.replies(server: 90, timeline: 20, repliers: 3), 90)
        XCTAssertEqual(OwnThreadsStore.replies(server: nil, timeline: 20, repliers: 3), 20)
        XCTAssertEqual(OwnThreadsStore.replies(server: nil, timeline: 0, repliers: 1), 1)
        let summaries = OwnThreadsStore.summaries(from: [source(root: event("$t", me, at: 1), latest: event("$r", "@b:x", at: 2), replies: 4)])
        XCTAssertEqual(summaries["!a:x|$t"], OwnThreadSummary(replies: 4, lastReply: Date(timeIntervalSince1970: 2),
                                                              latestIsOwn: false, repliers: 1, serverReplies: nil))
    }

    // MARK: Names and bots

    func testNamesAndBotsCarryIntoTheStore() {
        OwnThreads.reset()
        OwnThreads.setNames(["!a:x|$t": "Bugs in 1.0"])
        OwnThreads.setBots(["@blog:iphoneblog.de"])
        XCTAssertTrue(OwnThreads.isBot("@blog:iphoneblog.de"))
        XCTAssertFalse(OwnThreads.isBot("@bea:iphoneblog.de"))

        let store = OwnThreadsStore(client: nil, ownUserID: me, defaults: defaults)
        store.names = ["!a:x|$t": "Bugs in 1.0"]
        XCTAssertEqual(store.name(roomID: "!a:x", rootEventID: "$t"), "Bugs in 1.0")
        XCTAssertNil(store.name(roomID: "!a:x", rootEventID: "$other"))
    }

    // MARK: Texts

    func testGermanTextsMatchTabOne() {
        XCTAssertEqual(OwnThreadsStyle.replies(0), "Noch keine Antworten")
        XCTAssertEqual(OwnThreadsStyle.replies(1), "1 Antwort")
        XCTAssertEqual(OwnThreadsStyle.replies(5), "5 Antworten")
        XCTAssertEqual(OwnThreadsStyle.channel("allgemein"), "#allgemein")
        XCTAssertEqual(OwnThreadsStyle.channel("#allgemein"), "#allgemein")
        XCTAssertEqual(OwnThreadsStyle.emptyTitle, "Noch keine Threads")
    }

    func testPreviewShowsMentionsAsNames() {
        let html = #"<a href="https://matrix.to/#/@dominic:iphoneblog.de">@dominic:iphoneblog.de</a> Die Buttons"#
        let preview = OwnThreadPreview.make(body: "@dominic:iphoneblog.de Die Buttons", html: html, ownUserID: me) {
            $0 == "@dominic:iphoneblog.de" ? "Dominic" : nil
        }
        XCTAssertEqual(preview.text, "@Dominic Die Buttons")
        XCTAssertEqual(preview.mentions.map(\.userID), ["@dominic:iphoneblog.de"])
    }
}

#endif
