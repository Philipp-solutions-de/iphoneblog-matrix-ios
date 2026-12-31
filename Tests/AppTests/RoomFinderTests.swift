import XCTest
@testable import iphoneblog

/// A push or a link into a room nobody knows here (ios#659): it opens once the server has said what it
/// is, and no other room opens in its place.
@MainActor
final class RoomFinderTests: XCTestCase {
    private var router: Router!
    private var finder: RoomFinder!
    /// What is known here, and what the server's next answers add; nil: no answer.
    private var known: Set<String> = [], joined: Set<String> = [], request: Router.DirectRoute?
    private var answers: [(() -> Void)?] = []
    private var asked = 0, opened = 0, hasDirects = true

    override func setUp() async throws {
        router = Router()
        router.reset()
        router.isMember = true
        router.tab = .forYou
        makeFinder()
    }

    private func makeFinder() {
        finder = RoomFinder(router: router, host: .init(
            opens: { [unowned self] in known.contains($0) }, request: { [unowned self] _ in request },
            askDirects: { [unowned self] _ in
                asked += 1
                guard !answers.isEmpty else { return true }
                guard let answer = answers.removeFirst() else { return false }
                answer()
                return true
            },
            askRooms: { _ in true }, isJoined: { [unowned self] in joined.contains($0) }, hasDirects: { [unowned self] in hasDirects }, pause: .milliseconds(5), questions: 3, questionsWithoutAnswer: 4))
        router.looksFor = { [unowned self] in finder.takes($0, from: $1, open: $2) }
    }

    private func tap(_ room: String, from origin: Router.Origin = .outside) async {
        router.open(.message(roomID: room, eventID: "$e"), from: origin)
        await finder.search?.value
    }

    private func tapRequest(_ room: String?) async {
        finder.openRequest(room) { [unowned self] in opened += 1 }
        await finder.search?.value
    }

    func testAKnownRoomOpensAtOnce() {
        known = ["!a"]
        router.open(.room("!a"), from: .outside)
        XCTAssertEqual(router.currentRoomID, "!a")
        XCTAssertEqual(router.tab, .chat)
        XCTAssertEqual(asked, 0)
    }

    func testAnUnknownRoomOpensNoOther() async {
        await tap("!gone")
        XCTAssertNil(router.currentRoomID)
        XCTAssertEqual(router.tab, .forYou, "the reader stays where they were")
        XCTAssertEqual(router.places, Router.Places())
        XCTAssertEqual(router.notice, RoomFinder.Words.noRoom)
        XCTAssertEqual(asked, 3, "a push may come before the sync brought its room")
        router.notice = nil
        await tap("!gone", from: .screen)
        XCTAssertEqual(router.notice, RoomFinder.Words.noRoom)
        XCTAssertEqual(asked, 4, "a link waits for no sync")
    }

    /// Accepted on another device: the server names it, or the sync brings it a moment later.
    func testAConversationFoundOutOpens() async {
        router.isConversation = { [unowned self] in known.contains($0) }
        answers = [{}, { [unowned self] in known = ["!g"] }]
        await tap("!g")
        XCTAssertEqual(router.places.chatPath, [.directs, .direct(.conversation("!g", eventID: "$e"))])
        XCTAssertNil(router.currentRoomID)
        XCTAssertNil(router.notice)
    }

    func testARequestOpens() async {
        answers = [{ [unowned self] in request = .requests }]
        await tapRequest("!r")
        XCTAssertEqual(router.places.chatPath, [.directs, .direct(.requests)])
        XCTAssertNil(router.notice)
        XCTAssertEqual(asked, 1)
        // Also from a push that does not say it is one.
        request = nil
        router.places = Router.Places()
        answers = [{ [unowned self] in request = .request("!r") }]
        await tap("!r")
        XCTAssertEqual(router.places.chatPath, [.directs, .direct(.request("!r"))])
    }

    func testARequestAcceptedMeanwhileOpensAsAConversation() async {
        answers = [{ [unowned self] in known = ["!r"] }]
        await tapRequest("!r")
        XCTAssertEqual(opened, 1)
    }

    func testARequestThatIsGoneLeadsToDirekt() async {
        await tapRequest("!r")
        XCTAssertEqual(router.places.chatPath, [.directs])
        XCTAssertEqual(router.notice, RoomFinder.Words.noRequest)
        XCTAssertEqual(asked, 1, "the server's list is all there is")
    }

    func testARequestWhileTheyAreOffLeadsNowhere() async {
        hasDirects = false
        await tapRequest(nil)
        XCTAssertEqual(router.places, Router.Places())
        XCTAssertEqual(router.notice, RoomFinder.Words.noRequest)
    }

    func testNoAnswerSaysSo() async {
        answers = [nil, nil, nil, nil]
        await tapRequest("!r")
        XCTAssertEqual(asked, 4)
        XCTAssertEqual(router.places, Router.Places())
        XCTAssertEqual(router.notice, RoomFinder.Words.noAnswer)
    }

    func testAReaderWhoWentElsewhereStaysThere() async {
        answers = [{ [unowned self] in
            router.tab = .blog
            known = ["!a"]
        }]
        await tap("!a")
        XCTAssertEqual(router.tab, .blog)
        XCTAssertNil(router.currentRoomID)
        XCTAssertNil(router.notice)
    }

    /// The iPad's layout settles after the start and moves the tab: that is not the reader.
    func testALayoutThatSettlesDoesNotEndIt() async {
        router.tab = .chat
        answers = [{ [unowned self] in router.wide = true }, { [unowned self] in known = ["!a"] }]
        await tap("!a")
        XCTAssertEqual(router.places.foyerSelection, .room("!a"))
        XCTAssertEqual(router.tab, .foyer)
    }

    /// The app starts with a push and knows neither rooms nor membership yet. Once it knows that this is a
    /// member, the launch would go back to the last tab: that is not the reader either.
    func testTheLaunchsTabDoesNotEndIt() async throws {
        for last in [Router.Tab.forYou, .me] {
            for isRequest in [false, true] {
                try startedByAPush(last)
                XCTAssertEqual(router.tab, .chat, "setup: the last tab shows before the membership is known")
                (known, request, asked) = ([], nil, 0)
                // The membership first, what the push was for with the next answer.
                answers = [{ [unowned self] in router.isMember = true }, { [unowned self] in known = ["!a"] }]
                // As PushCenter asks: before anything goes to the router.
                if isRequest {
                    answers = [{ [unowned self] in
                        router.isMember = true
                        request = .request("!a")
                    }]
                    finder.openRequest("!a") {}
                } else {
                    XCTAssertTrue(finder.takes("!a", from: .outside) { [unowned self] in router.open(.room("!a"), from: .outside) })
                }
                await finder.search?.value
                XCTAssertEqual(router.tab, .chat, "\(last), \(isRequest)")
                if isRequest {
                    XCTAssertEqual(router.places.chatPath, [.directs, .direct(.request("!a"))], "\(last)")
                } else {
                    XCTAssertEqual(router.currentRoomID, "!a", "\(last)")
                }
                XCTAssertNil(router.notice)
            }
        }
    }

    private func startedByAPush(_ last: Router.Tab) throws {
        let suite = "RoomFinderTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defaults.removePersistentDomain(forName: suite)
        addTeardownBlock { defaults.removePersistentDomain(forName: suite) }
        defaults.set(last.rawValue, forKey: Router.lastTabKey)
        router = Router(defaults: defaults, remembersTab: true)
        router.currentRoomID = nil
        router.signedIn = true
        router.openSignedInLaunch()
        makeFinder()
    }

    /// In a room outside #one's list: the Foyer shows it, once the server said it is no conversation.
    /// The iPhone's #one would show another room in its place.
    func testARoomOutsideOneOpensInTheFoyerOnly() async {
        joined = ["!x"]
        await tap("!x")
        XCTAssertNil(router.currentRoomID)
        XCTAssertEqual(router.notice, RoomFinder.Words.noRoom)
        router.notice = nil
        router.wide = true
        asked = 0
        await tap("!x")
        XCTAssertEqual(router.places.foyerSelection, .room("!x"))
        XCTAssertNil(router.notice)
        XCTAssertEqual(asked, 1)
    }

    /// A room taken out of #one keeps its members, and "Threads" its threads: a tap there opens the
    /// thread over the list. The same thread from a push is still looked for.
    func testAThreadOfARoomOutsideOneOpensOverTheThreadsList() async {
        let thread = Router.ThreadRoute(roomID: "!x", rootEventID: "$root")
        joined = ["!x"]
        router.tab = .chat
        for list in [Router.ChatRoute.threads, .search(["!x"], current: nil)] {
            router.places.chatPath = [list]
            router.open(.thread(thread))
            XCTAssertEqual(router.places.chatPath, [list, .thread(thread)])
        }
        XCTAssertNil(router.notice)
        XCTAssertEqual(asked, 0)

        router.places.chatPath = [.threads]
        router.open(.thread(thread), from: .outside)
        await finder.search?.value
        XCTAssertEqual(router.places.chatPath, [.threads])
        XCTAssertEqual(router.notice, RoomFinder.Words.noRoom)
    }

    func testTheNextTapEndsTheSearch() async {
        known = ["!b"]
        router.open(.room("!a"), from: .outside)
        let first = finder.search
        router.open(.room("!b"), from: .outside)
        await first?.value
        XCTAssertEqual(router.currentRoomID, "!b")
        XCTAssertNil(router.notice)
    }

    /// A row of "Für dich" shows its room by itself, whatever #one's list says.
    func testARowOfFuerDichIsNotHeldUp() {
        router.open(.room("!a"), from: .forYou)
        XCTAssertEqual(router.places.forYouPath, [.room("!a")])
        XCTAssertEqual(asked, 0)
    }
}
