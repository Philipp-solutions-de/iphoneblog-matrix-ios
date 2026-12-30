import XCTest

/// "Zum ersten Neuen" after the server refused what the marks need (ios#626): a tap asks at once,
/// not only when the app's next try by itself is due.
struct FirstNewAgain {
    let app: XCUIApplication
    let proxy: CuttableProxy
    /// What the marks ask for and the proxy refuses, parts of `CuttableProxy.refuse`.
    let parts: [String]
    /// What the screen asks for beside them, refused and later slow as well.
    var others: [String] = []

    private var refusals: Int { parts.map(proxy.refusals(of:)).reduce(0, +) }
    /// Without URLSession's own repeats.
    private var requests: Int { parts.map(proxy.refusedRequests(of:)).reduce(0, +) }

    private func note(_ step: String) {
        let each = (parts + others).map { "\($0): \(proxy.refusedRequests(of: $0)) (\(proxy.refusals(of: $0)) with repeats)" }.joined(separator: ", ")
        XCTContext.runActivity(named: "ios626: \(step); refused \(each), in all \(proxy.refusals)") { _ in }
    }

    private var button: XCUIElement { app.buttons["room.firstNew"] }

    /// The button goes as soon as the place is found: one look, then a tap at its place.
    private func tap() -> Bool {
        guard let look = try? button.snapshot() else { return false }
        tap(look.frame)
        return true
    }

    private func tap(_ frame: CGRect) {
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    private func wait(_ seconds: TimeInterval, _ isDone: () -> Bool) -> Bool {
        let end = Date().addingTimeInterval(seconds)
        repeat {
            if isDone() { return true }
            RunLoop.current.run(until: Date().addingTimeInterval(0.2))
        } while Date() < end
        return isDone()
    }

    /// The app waits for its next try: none for 13 s, so the pause is one of 20 s or longer (5, 10, 20, …).
    private func waitForALongPause() -> Bool {
        var last = refusals, since = Date()
        return wait(150) {
            let now = refusals
            if now != last { (last, since) = (now, Date()) }
            return now > 0 && Date().timeIntervalSince(since) > 13
        }
    }

    /// - Parameter isThere: the first new message is on the screen.
    func check(isThere: () -> Bool) throws {
        XCTAssertTrue(button.waitForExistence(timeout: 30), "no way to the first new message")
        XCTAssertFalse(isThere(), "void: the first new message is on the screen before a tap")

        XCTAssertTrue(waitForALongPause(), "void: the app never paused, \(refusals) requests")
        let before = refusals
        note("before the first tap")
        XCTAssertTrue(tap(), "the button went without a tap")
        XCTAssertTrue(wait(4) { refusals > before }, "a tap while the app waits for its next try asks nothing")

        note("after the first tap")

        // Failed again: ten quick taps. One request at a time, and at least 2 s between two.
        _ = wait(6) { button.isEnabled }
        let place = try button.snapshot().frame, first = requests, start = Date()
        for _ in 1...10 { tap(place) }
        let took = Date().timeIntervalSince(start)
        let sent = requests - first
        note("10 taps in \(String(format: "%.1f", took)) s sent \(sent) requests")
        // One more for a try of the app's own.
        XCTAssertLessThanOrEqual(sent, Int(took / 2) + 2, "quick taps flood the server")

        // The server answers again, slowly: the button shows that it asks, and one tap is enough.
        XCTAssertTrue(waitForALongPause(), "void: the app never paused again")
        XCTAssertFalse(isThere(), "the first new message is there though the server refused")
        proxy.restore()
        for part in parts { proxy.delay(part, by: 3); proxy.count(part) }
        for part in others { proxy.delay(part, by: 3) }
        let tapped = Date()
        XCTAssertTrue(tap(), "the button went without a tap")
        XCTAssertTrue(wait(2.5) { (try? button.snapshot())?.value as? String == "Lädt" }, "the button does not show that it asks")
        // The first tap could be the first question at all; this one comes after a request that failed.
        let asked = wait(1) { parts.contains { proxy.counts(of: $0) > 0 } }
        XCTAssertTrue(asked, "a tap after a failed request asks nothing")
        XCTAssertTrue(wait(12) { isThere() }, "one tap does not lead to the first new message")
        XCTContext.runActivity(named: "ios626: there \(String(format: "%.1f", Date().timeIntervalSince(tapped))) s after the tap") { _ in }
        XCTAssertTrue(button.waitForNonExistence(timeout: 5), "Zum ersten Neuen stays at the first new message")
    }
}
