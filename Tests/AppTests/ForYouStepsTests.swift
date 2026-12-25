import IBChatKit
import XCTest
@testable import iphoneblog

/// "Für dich", its tab and the icon count each place by the step it has now (C83, C110).
@MainActor
final class ForYouStepsTests: XCTestCase {
    private typealias Note = MentionsModel.Mention
    private typealias Timeline = ReadPushCounts.Timeline

    private let one = "!one:x", blog = "!blog:x", chat = "!chat:x"

    /// Post `$n`, written at second n.
    private func note(_ n: Int, _ room: String, in root: String? = nil, names: Bool = false, by sender: String = "@anna:x",
                      unread: Bool = true, article: Bool = false) -> Note {
        Note(id: "$\(n)", roomID: room, place: .room(roomID: room, name: nil), senderID: sender, senderName: "Anna", body: "x",
             date: Date(timeIntervalSince1970: Double(n)), threadRoot: root, unread: unread, highlight: names, isArticle: article)
    }

    private struct Shown: Equatable {
        var list: Int, badge: Int
        init(_ list: Int, _ badge: Int) { (self.list, self.badge) = (list, badge) }
    }

    /// `old`: unread ones the server counts and its list has dropped. They mean nobody: those it keeps.
    private func shown(_ settings: ChatSteps.Settings?, _ notes: [Note], old: [Timeline: Int] = [:], blocked: Set<String> = []) -> Shown {
        let steps = ForYouSteps(settings: settings, rooms: [one], blog: blog)
        let unread = notes.filter(\.unread)
        var all = counts(unread)
        for (place, count) in old {
            if place.root == nil { all.rooms[place.roomID, default: 0] += count } else { all.threads[place, default: 0] += count }
        }
        let split = MentionsModel.split(steps.listed(notes), blocked: blocked)
        return Shown(split.shown.count, ForYouBadge.count(server: steps.counts(all, highlights: counts(unread.filter(\.highlight))),
                                                          notifications: split.shown, hidden: split.hiddenUnread))
    }

    private func counts(_ notes: [Note]) -> ReadPushCounts.Counts {
        var counts = ReadPushCounts.Counts(rooms: [one: 0, blog: 0, chat: 0])
        for note in notes {
            if let root = note.threadRoot {
                counts.threads[Timeline(roomID: note.roomID, root: root), default: 0] += 1
            } else {
                counts.rooms[note.roomID, default: 0] += 1
            }
        }
        return counts
    }

    private func room(_ step: ChatStep) -> ChatSteps.Settings { .init(rooms: [one: step]) }
    private func thread(_ room: String, _ step: ChatStep) -> ChatSteps.Settings { .init(threads: [ChatSteps.key(room, "$t"): step]) }

    /// The number on the room's row.
    private func row(_ settings: ChatSteps.Settings, _ notes: [Note]) -> ChatNews.Mark {
        let posts = notes.map { ChatNews.Post(id: $0.id, sender: $0.senderID, date: $0.date, mentionsMe: $0.highlight) }
        return ChatNews(account: .init(userID: "@me:x", mentionsOn: settings.mentionsOn))
            .mark(of: .init(id: one, posts: posts, joined: Date(timeIntervalSince1970: 0), step: settings.room(one), serverCount: notes.count))
    }

    /// The room was on Folgen: 60 unread, one names me.
    func testC83SixtyUnreadAndOneNamesMe() {
        let notes = (1...60).map { note($0, one, names: $0 == 7) }
        XCTAssertEqual(shown(room(.followed), notes), Shown(60, 60))
        XCTAssertEqual(row(room(.followed), notes), .mentions(60, others: true))
        XCTAssertEqual(shown(room(.muted), notes), Shown(1, 1))
        XCTAssertEqual(row(room(.muted), notes), .mentions(1))
        XCTAssertEqual(shown(room(.normal), notes), Shown(1, 1))
        XCTAssertEqual(shown(room(.followed), notes), Shown(60, 60), "nothing was marked as read")
    }

    /// The server's list drops them after a day, its count does not.
    func testC83PostsTooOldForTheListAreRightToo() {
        let notes = [note(100, one, names: true)], old = [Timeline(roomID: one, root: nil): 59]
        XCTAssertEqual(shown(room(.followed), notes, old: old), Shown(1, 60))
        XCTAssertEqual(shown(room(.muted), notes, old: old), Shown(1, 1))
        XCTAssertEqual(shown(room(.muted), [], old: old), Shown(0, 0))
    }

    func testC83AThreadHasItsOwnStep() {
        let notes = [note(1, one, in: "$t"), note(2, one, in: "$t"), note(3, one, in: "$t", names: true), note(4, one)]
        var steps = thread(one, .followed)
        XCTAssertEqual(shown(steps, notes), Shown(3, 3), "not the room's own post")
        steps.rooms = [one: .followed]
        XCTAssertEqual(shown(steps, notes), Shown(4, 4))
        steps.rooms = [one: .muted]
        XCTAssertEqual(shown(steps, notes), Shown(1, 1), "Stumm through the room")
        steps.lifted = [ChatSteps.key(one, "$t")]
        XCTAssertEqual(shown(steps, notes), Shown(3, 3), "let back in")
        XCTAssertEqual(shown(thread(one, .muted), notes), Shown(1, 1))
    }

    /// The Blog room has no step: its articles always count.
    func testC83ADiscussionHasAStepAndAnArticleHasNone() {
        let notes = [note(1, blog, article: true), note(2, blog, in: "$t"), note(3, blog, in: "$t", names: true)]
        XCTAssertEqual(shown(thread(blog, .followed), notes), Shown(3, 3))
        XCTAssertEqual(shown(thread(blog, .normal), notes), Shown(2, 2))
        XCTAssertEqual(shown(thread(blog, .muted), notes), Shown(2, 2))
    }

    func testADirectChatKeepsItsNumber() {
        let notes = [note(1, chat), note(2, chat), note(3, chat, in: "$t")]
        XCTAssertEqual(shown(room(.muted), notes), Shown(3, 3))
        XCTAssertEqual(shown(.init(), notes), Shown(3, 3))
    }

    /// Switched off, the server gives no highlight: a post that names me is one like any other.
    func testC108WithTheSwitchOff() {
        let notes = (1...3).map { note($0, one) }
        for (step, count) in [(ChatStep.followed, 3), (.normal, 0), (.muted, 0)] {
            let steps = ChatSteps.Settings(rooms: [one: step], mentionsOn: false)
            XCTAssertEqual(shown(steps, notes), Shown(count, count), "\(step)")
        }
    }

    /// The floor and the zero in ForYouBadge go by the shortened list.
    func testTheListCorrectsTheCountByWhatItShows() {
        let steps = ForYouSteps(settings: room(.normal), rooms: [one], blog: blog)
        let late = steps.listed([note(1, one, names: true), note(2, one)])
        XCTAssertEqual(ForYouBadge.count(server: steps.counts(counts([]), highlights: counts([])), notifications: late), 1, "new, and the counts are older")
        let read = steps.listed([note(1, one, names: true, unread: false), note(2, one)])
        let before = counts([note(1, one, names: true)])
        XCTAssertEqual(ForYouBadge.count(server: steps.counts(before, highlights: before), notifications: read), 0, "read here, and the counts are older")
    }

    /// A blocked sender's posts come off the count they are in, and only off that.
    func testBlockedPeopleComeOffTheRightCount() {
        let notes = [note(1, one, names: true), note(2, one, by: "@bert:x"), note(3, one, names: true, by: "@bert:x")]
        XCTAssertEqual(shown(room(.normal), notes, blocked: ["@bert:x"]), Shown(1, 1))
        XCTAssertEqual(shown(room(.followed), notes, blocked: ["@bert:x"]), Shown(1, 1))
    }

    /// A room without a count is one the member has left (ios#556). A muted one is not left: a post
    /// there that names me keeps its row, read or not, and list, number and tab agree.
    func testAMutedRoomIsNotALeftOne() {
        let left = "!left:x", steps = ForYouSteps(settings: room(.muted), rooms: [one, left], blog: blog)
        func check(_ notes: [Note], rows: [String], unread: Int, _ words: String) {
            let all = counts(notes.filter { $0.unread && $0.roomID != left })
            let server = steps.counts(all, highlights: counts(notes.filter { $0.unread && $0.highlight && $0.roomID != left }))
            let listed = steps.listed(notes), counted = ForYouBadge.perTimeline(server: server, notifications: listed)
            let shown = ForYouModel.conversations(listed, threads: [], names: [:], me: "@me:x", counted: counted)
            XCTAssertEqual(shown.map(\.roomID), rows, words)
            XCTAssertEqual(shown.reduce(0) { $0 + $1.unread }, unread, "rows, \(words)")
            XCTAssertEqual(ForYouModel.count(listed, counted: counted), unread, "above the list, \(words)")
            XCTAssertEqual(ForYouBadge.count(server: server, notifications: listed), unread, "tab, \(words)")
        }
        let gone = note(9, left, names: true)
        check([note(1, one), note(2, one, names: true), gone], rows: [one], unread: 1, "new")
        check([note(1, one), note(2, one, names: true, unread: false), gone], rows: [one], unread: 0, "read")
    }

    func testUntilTheStepsAreReadEverythingCounts() {
        let notes = [note(1, one), note(2, one, in: "$t"), note(3, blog, in: "$t"), note(4, blog, article: true), note(5, chat)]
        XCTAssertEqual(shown(nil, notes), Shown(5, 5))
    }
}
