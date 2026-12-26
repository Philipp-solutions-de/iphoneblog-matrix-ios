import XCTest

extension XCUIElement {
    /// Scrolls this element (a web view or a list) until `target` is hittable and its bottom edge
    /// is above `limit`, a y in the app's points (ios#576).
    ///
    /// Short held drags, not swipes: a swipe flings, and one fling could carry the target from
    /// under the floating tab bar past the top of the screen, where no further swipe up brings it
    /// back ("Diskussion 6 not reached"). A held drag moves the page by about its own length and
    /// stops; each is shorter than the zone the target must land in, so it cannot jump over it,
    /// and a target that is above the zone after all is brought back with a drag the other way.
    /// A target not in the tree yet is taken to be further down. Returns whether it got there.
    @discardableResult
    func scroll(_ target: XCUIElement, bottomAbove limit: CGFloat, in app: XCUIApplication, tries: Int = 40) -> Bool {
        let step = app.frame.height * 0.3
        func there() -> Bool { target.exists && target.isHittable && target.frame.maxY < limit }
        for _ in 0..<tries {
            if there() { return true }
            let frame = target.exists ? target.frame : .null
            // Above the zone: off the top, or under a bar there. Else below it or not loaded yet.
            let above = !frame.isEmpty && frame.maxY < limit
            let middle = coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let start = middle.withOffset(CGVector(dx: 0, dy: above ? -step / 2 : step / 2))
            let end = middle.withOffset(CGVector(dx: 0, dy: above ? step / 2 : -step / 2))
            start.press(forDuration: 0.05, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        }
        return there()
    }
}
