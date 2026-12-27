@testable import IBChatKit
import SwiftUI
import XCTest

/// The light behind a real row (ios#584): once for each message, also when the row is drawn late or
/// the table gives the message another cell. The app counts each light it begins.
@MainActor
final class ChatJumpRowTests: XCTestCase {
    private var windows: [UIWindow] = []

    override func tearDown() async throws { windows.forEach { $0.isHidden = true } }

    private final class List { }
    private let list = List()

    /// A row on screen, as a cell shows it.
    private func show(_ eventID: String) async throws -> UIWindow {
        let window = UIWindow(frame: CGRect(x: 0, y: 0, width: 300, height: 60))
        window.rootViewController = UIHostingController(rootView: Text("Punkt").modifier(ChatJumpFlash(eventID: eventID, list: ObjectIdentifier(list))))
        window.isHidden = false
        windows.append(window)
        try await Task.sleep(for: .milliseconds(200))
        return window
    }

    /// The main thread has other work.
    private func keepBusy(_ time: TimeInterval) { Thread.sleep(forTimeInterval: time) }

    /// Waits for the light, 5 s at most: a busy Mac draws the row late. Never there after that, the test is red.
    private func untilItLights(_ eventID: String, line: UInt = #line) async throws {
        for _ in 0..<100 where lights(eventID) == 0 { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertGreaterThan(lights(eventID), 0, "the row stays dark", line: line)
    }

    private func lights(_ eventID: String) -> Int { ChatJumpLight.shared.lit[eventID] ?? 0 }

    func testABusyAppStillLightsTheRowUp() async throws {
        let id = "$late-\(UUID())"
        _ = try await show(id)
        ChatJumpLight.shared.land(on: id)
        keepBusy(1.4) // as when a room opens
        try await untilItLights(id)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertEqual(lights(id), 1, "the row was drawn late and stays dark")
    }

    func testAnotherCellForTheMessageIsNoSecondLight() async throws {
        let id = "$cell-\(UUID())"
        let first = try await show(id)
        ChatJumpLight.shared.land(on: id)
        try await untilItLights(id)
        try await Task.sleep(for: .milliseconds(200))
        first.isHidden = true
        _ = try await show(id)
        XCTAssertEqual(lights(id), 1, "the message lit up again")
    }

    func testARowDrawnAgainLaterStaysDark() async throws {
        let id = "$again-\(UUID())"
        _ = try await show(id)
        ChatJumpLight.shared.land(on: id)
        try await untilItLights(id)
        try await Task.sleep(for: .seconds(2))
        _ = try await show(id)
        XCTAssertEqual(lights(id), 1, "scrolled back to, it lit up again")
    }
}
