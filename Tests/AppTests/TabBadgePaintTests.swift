@testable import iphoneblog
import UIKit
import XCTest

/// The iPad's bar draws its badges itself, and they are painted where they stand: Threads' mark
/// red, Für dich's count teal (ios#551).
@MainActor
final class TabBadgePaintTests: XCTestCase {
    private class FakeBarBadgeView: UIView { }
    /// Named like the view TabBadgeTint itself puts behind the tabs: "Badge" is in its name, too.
    private final class FakeHost<Content>: UIView { }
    private struct BadgeTint { }

    /// A tab as the bar draws it: its title, and the badge beside it.
    private func tab(_ title: String, x: CGFloat, count: String = "", in bar: UIView) -> UIView {
        let item = UIView(frame: CGRect(x: x, y: 0, width: 90, height: 40)), label = UILabel(), badge = FakeBarBadgeView(), number = UILabel()
        label.text = title
        number.text = count
        badge.frame = CGRect(x: 72, y: 0, width: 18, height: 18)
        badge.backgroundColor = .orange
        badge.addSubview(number)
        item.addSubview(label)
        item.addSubview(badge)
        bar.addSubview(item)
        return badge
    }

    private func window() -> (UIView, host: UIView) {
        let window = UIView(frame: CGRect(x: 0, y: 0, width: 800, height: 60))
        let host = FakeHost<BadgeTint>(frame: window.bounds)
        host.backgroundColor = .clear
        window.addSubview(host)
        return (window, host)
    }

    func testThreadsIsRedAndForYouTeal() {
        let (window, host) = window()
        let threads = tab("Threads\u{2002}", x: 400, count: "3", in: window), forYou = tab("Für dich\u{2002}", x: 500, count: "3", in: window)
        TabBadgeTint.TintView.paintBadges(in: window, colour: .green, chat: .red)
        XCTAssertEqual(threads.backgroundColor, .red)
        XCTAssertEqual(forYou.backgroundColor, .green)
        XCTAssertNotEqual(host.tintColor, .red, "its own view is no badge")
    }

    /// The Foyer's dot for a request (hub#234), as "one" has it.
    func testTheFoyerIsRed() {
        let (window, _) = window()
        let foyer = tab("Foyer\u{2002}", x: 300, in: window), forYou = tab("Für dich\u{2002}", x: 550, count: "2", in: window)
        TabBadgeTint.TintView.paintBadges(in: window, colour: .green, chat: .red)
        XCTAssertEqual(foyer.backgroundColor, .red)
        XCTAssertEqual(forYou.backgroundColor, .green)
    }

    /// Alone it is the first badge, and still not Threads'.
    func testForYouAloneIsTeal() {
        let (window, _) = window()
        let forYou = tab("Für dich\u{2002}", x: 500, count: "3", in: window)
        TabBadgeTint.TintView.paintBadges(in: window, colour: .green, chat: .red)
        XCTAssertEqual(forYou.backgroundColor, .green)
    }

    /// A dot on the Foyer beside Threads' mark takes no more room than one of them alone: the upright
    /// iPad's bar has none left (ios#551).
    func testTwoMarksTakeTheRoomOfOne() {
        let font = UIFont.systemFont(ofSize: 17, weight: .medium)
        func width(_ titles: [String]) -> CGFloat { titles.reduce(0) { $0 + ($1 as NSString).size(withAttributes: [.font: font]).width } }
        let one = width([MainView.roomForBadge("Foyer", wide: true), MainView.roomForBadge("Threads", wide: false)])
        let both = width(["Foyer", "Threads"].map { MainView.roomForBadge($0, wide: true, half: true) })
        XCTAssertLessThanOrEqual(both, one + 0.5)
        XCTAssertGreaterThan(both, width(["Foyer", "Threads"]), "no room for the marks")
    }
}
