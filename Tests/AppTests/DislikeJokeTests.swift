// TEMPORARY JOKE, REMOVE LATER, with App/Sources/Blog/DislikeJoke.swift.
import XCTest
@testable import iphoneblog

@MainActor
final class DislikeJokeTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: DislikeJokeStore!

    override func setUp() {
        super.setUp()
        defaults = UserDefaults(suiteName: "DislikeJokeTests")
        defaults.removePersistentDomain(forName: "DislikeJokeTests")
        store = DislikeJokeStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: "DislikeJokeTests")
        super.tearDown()
    }

    func testATapTogglesThePostAndOnlyThatPost() {
        XCTAssertFalse(store.isOn("123"))
        XCTAssertEqual(DislikeJoke.reply(to: ["op": "toggle", "id": "123"], store: store) as? Bool, true)
        XCTAssertTrue(store.isOn("123"))
        XCTAssertFalse(store.isOn("124"))
        XCTAssertEqual(DislikeJoke.reply(to: ["op": "toggle", "id": "123"], store: store) as? Bool, false)
        XCTAssertNil(defaults.object(forKey: DislikeJokeStore.prefix + "123"), "off leaves no key behind")
    }

    func testTheStateOutlivesTheStoreLikeAnAppRestart() {
        store.toggle("42")
        let again = DislikeJokeStore(defaults: UserDefaults(suiteName: "DislikeJokeTests")!)
        let states = DislikeJoke.reply(to: ["op": "get", "ids": ["42", "43"]], store: again) as? [String: Bool]
        XCTAssertEqual(states, ["42": true, "43": false])
    }

    /// The guard: what is not a post id never becomes a UserDefaults key.
    func testAnythingButAPostIDIsRefused() {
        for bad: Any in ["", "12a", "../x", "١٢", String(repeating: "9", count: 21), 123] {
            XCTAssertNil(DislikeJoke.reply(to: ["op": "toggle", "id": bad], store: store), "\(bad)")
        }
        XCTAssertNil(DislikeJoke.reply(to: ["op": "delete", "id": "1"], store: store))
        XCTAssertNil(DislikeJoke.reply(to: "toggle", store: store))
        XCTAssertEqual(DislikeJoke.reply(to: ["op": "get", "ids": ["1", "x"]], store: store) as? [String: Bool], ["1": false])
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.filter { $0.hasPrefix(DislikeJokeStore.prefix) }.isEmpty)
    }

    func testTheScriptIsAnAccessibleButtonOnlyInTheAppView() {
        let source = DislikeJoke.script
        XCTAssertTrue(source.contains("app=1"))
        XCTAssertTrue(source.contains(".post__discussion"))
        XCTAssertTrue(source.contains("button.type = 'button'"))
        XCTAssertTrue(source.contains("aria-label"))
        XCTAssertTrue(source.contains("aria-pressed"))
        XCTAssertTrue(source.contains("prefers-reduced-motion"))
        XCTAssertFalse(source.contains("fetch("), "nothing is sent anywhere")
        XCTAssertFalse(source.contains("XMLHttpRequest"))
    }
}
