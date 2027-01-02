import XCTest
@testable import iphoneblog

/// The start never makes the Blog's web view for a tab nobody looks at; it comes after the first
/// messages, or after a while without any.
@MainActor
final class BlogPreloadTests: XCTestCase {
    private var made = 0
    private let blank = URL(string: "about:blank")! // swiftlint:disable:this force_unwrapping

    private func model() -> AppModel {
        AppModel(makeBlogWeb: { [unowned self, blank] in
            made += 1
            return BlogWebModel(start: blank)
        })
    }

    override func tearDown() async throws { StartTrace.onFirstMessages = nil }

    private func until(_ seconds: Double = 5, _ isSo: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !isSo(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
    }

    func testTheTabsDoNotMakeThePage() {
        let model = model()
        model.tabsAppeared()
        XCTAssertEqual(made, 0, "the start made the Blog's web view")
    }

    func testTheFirstMessagesBringThePage() async {
        let model = model()
        model.tabsAppeared()
        StartTrace.firstMessages()
        XCTAssertEqual(made, 0, "made while the messages are drawn")
        await until(4) { made > 0 } // before the limit of 5 s
        XCTAssertEqual(made, 1)
        withExtendedLifetime(model) {}
    }

    /// The Blog tab first, then the messages: one page, never a second.
    func testTheBlogTabDoesNotWait() async {
        let model = model()
        model.tabsAppeared()
        let page = model.blogWeb
        XCTAssertEqual(made, 1)
        StartTrace.firstMessages()
        try? await Task.sleep(for: .seconds(1))
        XCTAssertEqual(made, 1)
        XCTAssertTrue(model.blogWeb === page)
    }

    /// The Blog tab tapped again goes to the page's start (ios#371, ios#481), also when the tabs were
    /// built before the page.
    func testTheWayHomeReachesThePage() {
        let model = model()
        model.tabsAppeared()
        model.router.blogHome?()
        XCTAssertEqual(made, 1)
    }

    func testWithoutMessagesThePageComesAfterAWhile() async {
        var loads = 0
        let preload = BlogPreload(limit: .milliseconds(100), settle: .seconds(60)) { loads += 1 }
        preload.begin()
        XCTAssertEqual(loads, 0)
        await until { loads > 0 }
        XCTAssertEqual(loads, 1)
        // A sign-in builds the tabs again, and its first messages come later.
        preload.begin()
        preload.messagesShown()
        try? await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(loads, 1)
    }

    /// The messages came while the limit still ran: it does not load a second time.
    func testItLoadsOnce() async {
        var loads = 0
        let preload = BlogPreload(limit: .milliseconds(200), settle: .milliseconds(20)) { loads += 1 }
        preload.begin()
        preload.messagesShown()
        preload.messagesShown()
        try? await Task.sleep(for: .milliseconds(600))
        XCTAssertEqual(loads, 1)
    }
}
