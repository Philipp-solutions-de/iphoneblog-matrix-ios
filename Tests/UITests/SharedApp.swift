import XCTest

/// One running app for the UI tests of a shard, instead of a launch per test (docs/ui-tests.md).
///
/// A launch costs about 10 s: terminate, launch, the automation session, the session restore
/// and the first sync. Most tests launch only to reach a start place (IPHONEBLOG_START_TAB,
/// _ROOM, _THREAD …), so `SharedApp.launch(app)` keeps the app that runs and moves it there
/// with a start link (`<scheme>://iphoneblog-ui-test-start?…`, the app's TestStart, debug builds only), which
/// first clears what the last test left open.
///
/// It launches afresh, as `app.launch()` did, when
/// - the test launched before: a second launch in a test checks what survives a launch (a read
///   state, a thread's start, #99), so it must be a real one;
/// - the launch environment or arguments differ from the running app's, apart from the start
///   place (another user, signed out, a fixture, an appearance, a failure switch);
/// - the app is not in front (terminated, sent home, crashed);
/// - the environment holds a switch the app acts on only at launch (IPHONEBLOG_PLAYBACK_RESET);
/// - the last test failed: its state may be anything, and the next test starts clean;
/// - `fresh: true`: a test whose point is the first moments after a launch.
enum SharedApp {
    private static var running: XCUIApplication?
    private static var runningKey: String?
    private static let observer = Observer()
    /// Launches in the current test, from the observer.
    fileprivate static var launchesInTest = 0
    /// Counts for the end of the run, written to the log: how many launches the sharing saved.
    private(set) static var launched = 0
    private(set) static var reused = 0

    /// The start place's keys; everything else in the environment needs a launch to change.
    private static let startPrefix = "IPHONEBLOG_START_"
    private static let scheme = "de.iphoneblog.chat"
    /// Launch environment entries the app acts on only while it starts.
    /// IPHONEBLOG_OPEN_URL is read once in AppModel's start, so a reused app would ignore it.
    private static let launchActions: Set<String> = ["IPHONEBLOG_PLAYBACK_RESET", "IPHONEBLOG_PLAYBACK_SEED", "IPHONEBLOG_EPISODES_CACHE_RESET", "IPHONEBLOG_OPEN_URL",
                                                      "IPHONEBLOG_OPEN_PUSH"]

    /// Launches `app` with its launchEnvironment and launchArguments, or moves the running app
    /// to the same start place. Use the returned app.
    @discardableResult
    static func launch(_ app: XCUIApplication, fresh: Bool = false) -> XCUIApplication {
        observer.register()
        quiet(app)
        launchesInTest += 1
        let start = app.launchEnvironment.filter { $0.key.hasPrefix(startPrefix) && !$0.value.isEmpty }
        let key = Self.key(app)
        // Switches that act once at launch (a playback reset or seed) need a launch to act.
        let atLaunch = app.launchEnvironment.keys.contains { launchActions.contains($0) }
        if !fresh, !atLaunch, launchesInTest == 1, let running, runningKey == key, running.state == .runningForeground,
           let link = link(start) {
            running.open(link)
            reused += 1
            return running
        }
        print("SharedApp: launch, \(reason(fresh: fresh, atLaunch: atLaunch, key: key))")
        app.launch()
        launched += 1
        running = app
        runningKey = key
        return app
    }

    /// Mutes the app's videos and episodes (docs/ui-tests.md, "Quiet"): a test that plays one
    /// would play it through the Mac's speakers. TEST_RUNNER_IPHONEBLOG_SOUND=1 keeps the sound.
    static func quiet(_ app: XCUIApplication) {
        guard ProcessInfo.processInfo.environment["IPHONEBLOG_SOUND"] != "1" else { return }
        app.launchEnvironment["IPHONEBLOG_MUTED"] = "1"
    }

    /// Forgets the running app, so the next test launches it (a failed test, a test that changes
    /// what the app remembers).
    static func drop() {
        running?.terminate()
        running = nil
        runningKey = nil
    }

    /// Why this test launches instead of reusing the running app, for the log: the figures at the
    /// end of a run say how many launches there were, this line says which ones could go.
    private static func reason(fresh: Bool, atLaunch: Bool, key: String) -> String {
        if fresh { return "fresh: true" }
        if atLaunch { return "a launch-only switch" }
        if launchesInTest > 1 { return "the test's second launch" }
        guard let running, let runningKey else { return "no app running" }
        if runningKey != key {
            let was = Set(runningKey.split(separator: "\n")), now = Set(key.split(separator: "\n"))
            let names = now.symmetricDifference(was).map { $0.split(separator: "=").first.map(String.init) ?? "" }
            return "another environment: " + Set(names).sorted().joined(separator: " ")
        }
        return "the app is not in front (\(running.state.rawValue))"
    }

    private static func key(_ app: XCUIApplication) -> String {
        let env = app.launchEnvironment.filter { !$0.key.hasPrefix(startPrefix) }.sorted { $0.key < $1.key }
        return env.map { "\($0.key)=\($0.value)" }.joined(separator: "\n") + "\n" + app.launchArguments.joined(separator: " ")
    }

    /// Opens a start place in the running app by the start link, as a reused app is (ios#587: a
    /// sign-in at launch forgets the launch's start room).
    static func open(_ app: XCUIApplication, start: [String: String]) {
        if let link = link(start.filter { $0.key.hasPrefix(startPrefix) }) { app.open(link) }
    }

    private static func link(_ start: [String: String]) -> URL? {
        var link = URLComponents()
        link.scheme = scheme
        link.host = "iphoneblog-ui-test-start"
        link.queryItems = start.sorted { $0.key < $1.key }
            .map { URLQueryItem(name: String($0.key.dropFirst(startPrefix.count)).lowercased(), value: $0.value) }
        // An empty query still resets to the Blog tab, as a launch without a start place does.
        if link.queryItems?.isEmpty == true { link.queryItems = [URLQueryItem(name: "tab", value: "blog")] }
        return link.url
    }

    private final class Observer: NSObject, XCTestObservation {
        private var registered = false

        func register() {
            guard !registered else { return }
            registered = true
            XCTestObservationCenter.shared.addTestObserver(self)
        }

        func testCaseWillStart(_ testCase: XCTestCase) {
            SharedApp.launchesInTest = 0
        }

        func testCaseDidFinish(_ testCase: XCTestCase) {
            if testCase.testRun?.hasSucceeded == false { SharedApp.drop() }
        }

        func testBundleDidFinish(_ testBundle: Bundle) {
            print("SharedApp: \(SharedApp.launched) launches, \(SharedApp.reused) tests reused the running app")
        }
    }
}

extension XCUIApplication {
    /// Back one screen: the thread's own back button when the thread is open over a #one room,
    /// whose header is part of the page there (#330), otherwise the navigation bar's.
    func tapBack() {
        let own = buttons["thread.back"]
        if own.exists, own.isHittable { own.tap() } else { navigationBars.buttons.firstMatch.tap() }
    }
}

/// A thread opened from "Für dich". The iPhone pushes it over the list; on the iPad's wide window it
/// stands beside the list, whose cards show reply text too, and has no way back: another row takes its place.
extension XCUIApplication {
    private static var isPad: Bool { UIDevice.current.userInterfaceIdiom == .pad }
    /// Where the thread begins (`ForYouView`: the list's width).
    static var threadMinX: CGFloat { isPad ? 380 : 0 }
    /// The thread's own list: the iPad's "Für dich" is a collection view.
    var threadScope: XCUIElement { Self.isPad ? tables.firstMatch : self }
    /// The thread's title; the iPad's card has none, only the way to the room in its corner.
    var threadHeader: XCUIElement { descendants(matching: .any)[Self.isPad ? "thread.room" : "thread.header"].firstMatch }

    /// A tab: in the tab bar on the iPhone, at the top on the iPad, outside any element XCUITest calls a tab bar.
    func tab(_ name: String) -> XCUIElement {
        Self.isPad ? buttons.matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch : tabBars.buttons[name]
    }

    /// The thread to go to when one closes on the iPad; to be made before the test's own.
    static func makeOtherThread(_ me: TestServer, _ anna: TestServer, in room: String) throws {
        guard isPad else { return }
        let root = try me.send("Daneben \(Int.random(in: 10000...99999))", in: room)
        _ = try anna.send("Andere Antwort", in: room, mention: me.userID, thread: root)
    }

    /// Leaves the thread opened from "Für dich".
    func closeThread() {
        guard Self.isPad else {
            tapBack()
            return XCTAssertTrue(threadHeader.waitForNonExistence(timeout: 10), "the thread did not close")
        }
        buttons.matching(NSPredicate(format: "identifier == 'foryou.thread' AND label CONTAINS 'Daneben '")).firstMatch.tap()
        let other = threadScope.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Andere Antwort' OR value CONTAINS 'Andere Antwort'"))
        XCTAssertTrue(other.firstMatch.waitForExistence(timeout: 20), "the other thread did not open")
    }
}
