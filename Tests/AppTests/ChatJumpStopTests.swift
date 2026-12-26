@testable import IBChatKit
import UIKit
import XCTest

/// The reader's finger stops the glide to a message: it lights up if it is on screen by then, and
/// not seconds later when the reader scrolls to it (ios#584).
@MainActor
final class ChatJumpStopTests: XCTestCase, UITableViewDataSource {
    private var window: UIWindow!, table: UITableView!, jump: ChatJump!
    private let id = "$stop-\(UUID())"

    func tableView(_ tableView: UITableView, numberOfRowsInSection section: Int) -> Int { 200 }
    func tableView(_ tableView: UITableView, cellForRowAt indexPath: IndexPath) -> UITableViewCell { UITableViewCell() }

    override func setUp() async throws {
        window = UIWindow(frame: CGRect(x: 0, y: 0, width: 400, height: 800))
        table = UITableView(frame: window.bounds)
        table.rowHeight = 50
        table.estimatedRowHeight = 0
        table.dataSource = self
        window.addSubview(table)
        window.isHidden = false
        table.layoutIfNeeded()
        let id = id
        jump = ChatJump(tableView: table) { $0 == id ? IndexPath(row: 100, section: 0) : nil } bars: { (100, 140) }
    }

    override func tearDown() async throws { window.isHidden = true }

    func testStoppedBeforeTheMessageIsOnScreenItStaysDark() throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "no glide")
        jump.go(to: id, animated: true)
        jump.cancel()
        XCTAssertNil(ChatJumpLight.shared.landing(on: id), "it would light up when the reader scrolls to it")
    }

    func testStoppedWithTheMessageOnScreenItLightsUp() throws {
        try XCTSkipIf(UIAccessibility.isReduceMotionEnabled, "no glide")
        jump.go(to: id, animated: true)
        table.setContentOffset(CGPoint(x: 0, y: 5025 - 350), animated: false) // 50 points short of the middle
        jump.cancel()
        XCTAssertNotNil(ChatJumpLight.shared.landing(on: id))
    }
}
