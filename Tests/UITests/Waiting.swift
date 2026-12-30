import XCTest

// Waits on a condition, not on the clock (ios#405). A fixed sleep costs its full time on every
// run and still fails when the machine is slower than the guess; these return as soon as the
// condition holds, and `assertStays` fails at the first moment a "must stay" check breaks.

extension XCTestCase {
    /// Waits until `condition` holds; whether it did within `timeout`.
    @discardableResult
    func waitUntil(timeout: TimeInterval, _ condition: @escaping () -> Bool) -> Bool {
        if condition() { return true }
        let predicate = NSPredicate { _, _ in condition() }
        return XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: predicate, object: nil)], timeout: timeout) == .completed
    }

    /// Checks that `condition` holds for the whole of `duration`, for something that must not
    /// change after a sync or a refetch. Fails at the first moment it breaks, not at the end.
    func assertStays(for duration: TimeInterval, _ message: @autoclosure () -> String,
                     file: StaticString = #filePath, line: UInt = #line, _ condition: @escaping () -> Bool) {
        let broken = NSPredicate { _, _ in !condition() }
        let expectation = XCTNSPredicateExpectation(predicate: broken, object: nil)
        if XCTWaiter.wait(for: [expectation], timeout: duration) == .completed {
            XCTFail(message(), file: file, line: line)
        }
    }
}

extension XCUIElement {
    /// Waits until the element is on screen and can take a tap; whether it could within `timeout`.
    @discardableResult
    func waitUntilHittable(timeout: TimeInterval) -> Bool {
        guard waitForExistence(timeout: timeout) else { return false }
        let hittable = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isHittable == true"), object: self)
        return XCTWaiter.wait(for: [hittable], timeout: timeout) == .completed
    }
}

extension XCUIApplication {
    /// + › Fotos, the library's first picture into the strip above the composer.
    func pickLibraryPhoto() {
        buttons["composer_toolbar-open_compose_options"].tap()
        let photos = buttons["room-attachment_picker_photo_library"]
        XCTAssertTrue(photos.waitForExistence(timeout: 5), "no Fotos in the + menu")
        photos.tap()
        let picture = PhotoPicker.firstPicture(in: self)
        sleep(1) // the sheet slides in; the picture is not hittable until it rests
        picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        let add = buttons["Add"]
        XCTAssertTrue(add.waitForExistence(timeout: 5), "the picker has no Fertig")
        add.tap()
        XCTAssertTrue(buttons["composer.attachment"].firstMatch.waitForExistence(timeout: 60), "the picture is not in the strip")
    }
}

/// The system's photo picker, which runs outside the app.
enum PhotoPicker {
    /// The library's first picture, once the picker shows it. When none comes, the failure says what
    /// is there instead (nightly run 2026-12-30: no pictures for 45 s, and at once on the second
    /// try): the labels in the message, which is all a CI log keeps, and the screen and the element
    /// tree in the result bundle.
    static func firstPicture(in app: XCUIApplication, file: StaticString = #filePath, line: UInt = #line) -> XCUIElement {
        let picture = app.images.matching(NSPredicate(format: "label BEGINSWITH 'Photo' OR label BEGINSWITH 'Foto'")).firstMatch
        guard !picture.waitForExistence(timeout: 45) else { return picture }
        XCTFail("the photo picker shows no pictures; \(ScreenReport.make(app, "photo-picker-without-pictures"))", file: file, line: line)
        return picture
    }

    /// The GIFs build.sh puts into the library: every picture but the photo dated 2001-01-01
    /// (scripts/build.sh, test_photos), whatever day the library imported them.
    static func gifs(in app: XCUIApplication) -> XCUIElementQuery {
        app.images.matching(NSPredicate(format: "(label BEGINSWITH 'Foto' OR label BEGINSWITH 'Photo' OR label CONTAINS 'GIF') AND NOT (label CONTAINS '2001')"))
    }
}

/// What stands on the screen, for a test that did not find what it looked for.
enum ScreenReport {
    /// The labels, for the failure's message, which is all a CI log keeps; the screen and the element
    /// tree go into the result bundle. All from one snapshot: asked one by one, an element that has
    /// gone meanwhile fails the test with an error of its own.
    static func make(_ app: XCUIApplication, _ name: String) -> String {
        let root = try? app.snapshot()
        var labels: [XCUIElement.ElementType: [String]] = [:], tree = ""
        func walk(_ node: XCUIElementSnapshot, _ depth: Int) {
            labels[node.elementType, default: []].append(node.label)
            tree += String(repeating: " ", count: depth) + "\(node.elementType.rawValue) \(node.frame) '\(node.identifier)' '\(node.label.prefix(80))'\n"
            node.children.forEach { walk($0, depth + 1) }
        }
        if let root { walk(root, 0) }
        XCTContext.runActivity(named: name) { activity in
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()), text = XCTAttachment(string: tree)
            shot.name = name
            text.name = name + "-tree"
            for attachment in [shot, text] {
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        }
        guard root != nil else { return "the screen gave no element tree" }
        func some(_ type: XCUIElement.ElementType) -> [String] { (labels[type] ?? []).filter { !$0.isEmpty }.prefix(15).map { String($0.prefix(60)) } }
        return "texts: \(some(.staticText)), buttons: \(some(.button)), images: \(some(.image)), spinners: \(labels[.activityIndicator]?.count ?? 0)"
    }
}
