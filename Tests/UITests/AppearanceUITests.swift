import XCTest

/// Darstellung on Ich (2026-12-07, #231): Dunkel and Hell change the page at once, without a
/// relaunch, whatever the simulator's own setting; the test leaves it on Automatisch.
final class AppearanceUITests: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() {
        continueAfterFailure = false
    }

    func testDarstellungSwitchesTheWholeApp() throws {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], let user = env["IPHONEBLOG_TEST_USER"],
              let password = env["IPHONEBLOG_TEST_PASSWORD"] else {
            throw XCTSkip("no test homeserver configured")
        }
        let app = XCUIApplication()
        app.launchEnvironment = [
            "IPHONEBLOG_NO_PUSH_PROMPT": "1",
            "IPHONEBLOG_START_TAB": "me",
            "IPHONEBLOG_HOMESERVER": server,
            "IPHONEBLOG_DEV_USER": user,
            "IPHONEBLOG_DEV_PASSWORD": password,
            "IPHONEBLOG_ONE_ALIAS": env["IPHONEBLOG_ONE_ALIAS"] ?? "",
            "IPHONEBLOG_BLOG_ALIAS": env["IPHONEBLOG_BLOG_ALIAS"] ?? "",
            "IPHONEBLOG_CHANNEL_ALIAS": env["IPHONEBLOG_CHANNEL_ALIAS"] ?? "",
        ]
        app.launchArguments += ["-AppleLanguages", "(de)", "-AppleLocale", "de_DE"]
        SharedApp.launch(app)
        let picker = app.buttons["me.appearance"]
        XCTAssertTrue(picker.waitForExistence(timeout: 120), "no Darstellung under Ich")
        XCTAssertEqual(picker.label, "Darstellung")

        choose("Dunkel", in: app)
        XCTAssertLessThan(pageBrightness(app), 0.2, "Dunkel left a light page")
        choose("Hell", in: app)
        XCTAssertGreaterThan(pageBrightness(app), 0.8, "Hell left a dark page")
        add(XCTAttachment(screenshot: app.screenshot()))
        choose("Automatisch", in: app)
        XCTAssertEqual(picker.value as? String, "Automatisch")
    }

    private func choose(_ label: String, in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) {
        app.buttons["me.appearance"].tap()
        let item = app.buttons[label].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10), "no \(label) in the menu", file: file, line: line)
        item.tap()
        let picker = app.buttons["me.appearance"]
        let shown = NSPredicate(format: "value == %@", label)
        XCTAssertEqual(XCTWaiter.wait(for: [expectation(for: shown, evaluatedWith: picker)], timeout: 10), .completed,
                       "Darstellung does not read \(label)", file: file, line: line)
        // The colours change with the trait; give the menu time to close.
        _ = app.wait(for: .runningForeground, timeout: 1)
        Thread.sleep(forTimeInterval: 0.8)
    }

    /// Brightness, 0 to 1, of the page's grey left of the groups halfway down the screen.
    private func pageBrightness(_ app: XCUIApplication) -> CGFloat {
        let image = app.screenshot().image
        guard let cg = image.cgImage else { return -1 }
        let x = Int(6 * image.scale), y = cg.height / 2
        var pixel = [UInt8](repeating: 0, count: 4)
        let context = CGContext(data: &pixel, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(cg, in: CGRect(x: -x, y: y - cg.height + 1, width: cg.width, height: cg.height))
        return (CGFloat(pixel[0]) + CGFloat(pixel[1]) + CGFloat(pixel[2])) / (3 * 255)
    }
}
