import SwiftUI
import XCTest
@testable import iphoneblog

/// The #one room bar measures each room's name once, not every name for every pill at every redraw:
/// with many rooms that kept the main thread busy for seconds after the start.
@MainActor
final class RoomBarWidthsTests: XCTestCase {
    private func rooms(_ count: Int) -> [ChatSession.OneRoom] {
        (1...count).map { .init(id: "!\($0):x", name: "raum-\($0)-\(UUID().uuidString.prefix(4))", topic: nil, locked: false) }
    }

    private func bar(_ rooms: [ChatSession.OneRoom], open: Int) -> some View {
        RoomBar(rooms: rooms, current: rooms[open].id, summary: { _ in nil }, select: { _ in })
    }

    func testEachNameIsMeasuredOnceHoweverOftenTheBarIsDrawn() async throws {
        let rooms = rooms(43), before = TextWidths.shared.measurements
        let host = UIHostingController(rootView: bar(rooms, open: 0))
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 402, height: 80))
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await settle(window)
        XCTAssertEqual(TextWidths.shared.measurements - before, 43, "drawn for the first time")

        for open in 1...10 {
            host.rootView = bar(rooms, open: open)
            try await settle(window)
        }
        XCTAssertEqual(TextWidths.shared.measurements - before, 43, "drawn ten more times")
    }

    func testAKeptWidthIsTheMeasuredOne() {
        let widths = TextWidths()
        for font in [UIFont.systemFont(ofSize: 15, weight: .semibold), .monospacedDigitSystemFont(ofSize: 12, weight: .bold)] {
            for text in ["#allgemein", "#Mac und iPad", "12", ""] {
                let measured = ceil((text as NSString).size(withAttributes: [.font: font]).width)
                XCTAssertEqual(widths.width(of: text, font), measured)
                XCTAssertEqual(widths.width(of: text, font), measured, "asked again")
            }
        }
        XCTAssertEqual(widths.measurements, 8)
    }

    private func settle(_ window: UIWindow) async throws {
        try await Task.sleep(for: .milliseconds(100))
        window.layoutIfNeeded()
    }
}
