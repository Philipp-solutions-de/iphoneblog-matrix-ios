import Combine
@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// Rows that grow while the reader looks at them (thread cards that come late, hub#198) leave the
/// top message on screen in its place. A real table, flipped as the timeline's is.
@MainActor
final class KeepPlaceTests: XCTestCase {
    private final class Model: ObservableObject { var grown = false }

    private struct Row: View {
        @ObservedObject var model: Model
        let number: Int
        var body: some View {
            VStack(spacing: 0) {
                Text("\(number)").frame(height: 40)
                if model.grown, number.isMultiple(of: 2) { Color.red.frame(height: 50) }
            }
        }
    }

    private var window: UIWindow!
    private var table: UITableView!
    private typealias Section = TimelineTableViewController.TimelineSection
    private typealias Item = TimelineItemIdentifier.UniqueID
    private var source: UITableViewDiffableDataSource<Section, Item>!
    private let model = Model()
    /// The furthest the top row was drawn from its place while the rows grew.
    private var furthest: CGFloat = 0

    override func setUp() async throws {
        try await super.setUp()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 0, width: 390, height: 700)
        let controller = UIViewController()
        table = UITableView(frame: window.bounds)
        table.transform = CGAffineTransform(scaleX: 1, y: -1)
        table.register(UITableViewCell.self, forCellReuseIdentifier: "row")
        controller.view.addSubview(table)
        window.rootViewController = controller
        window.isHidden = false
        source = .init(tableView: table) { [model] table, path, item in
            let cell = table.dequeueReusableCell(withIdentifier: "row", for: path)
            cell.contentConfiguration = UIHostingConfiguration { Row(model: model, number: Int(item.value) ?? 0) }.margins(.vertical, 0)
            cell.contentView.transform = CGAffineTransform(scaleX: 1, y: -1)
            return cell
        }
        var snapshot = NSDiffableDataSourceSnapshot<Section, Item>()
        snapshot.appendSections([.main])
        snapshot.appendItems((0..<100).map { Item("\($0)") })
        await source.apply(snapshot, animatingDifferences: false)
    }

    override func tearDown() async throws {
        window.isHidden = true
        window = nil
        try await super.tearDown()
    }

    /// The top edges of the rows on screen, from the screen's top.
    private func tops() -> [Item: CGFloat] {
        Dictionary(uniqueKeysWithValues: (table.indexPathsForVisibleRows ?? []).map {
            (source.itemIdentifier(for: $0)!, table.contentOffset.y + table.bounds.height - table.rectForRow(at: $0).maxY)
        })
    }

    /// How far the top row on screen moved while every second row grew; nil when it left the screen.
    private func growth(from offset: CGFloat, keeping: Bool) async throws -> CGFloat? {
        table.layoutIfNeeded()
        table.contentOffset.y = offset
        table.layoutIfNeeded()
        try await Task.sleep(for: .milliseconds(300))
        let jump = ChatJump(tableView: table) { _ in nil } bars: { (0, 0) }
        let before = tops(), top = try XCTUnwrap(before.filter { $0.value >= 0 }.min { $0.value < $1.value })
        model.grown = true
        if keeping { ChatJump.keepPlaces() }
        model.objectWillChange.send()
        // Also on the way there: what is drawn, frame by frame.
        furthest = 0
        for _ in 0..<60 {
            if let row = source.indexPath(for: top.key), let cell = table.cellForRow(at: row),
               let shown = cell.layer.presentation(), let screen = table.layer.presentation() {
                let y = screen.bounds.minY + screen.bounds.height - shown.frame.maxY
                furthest = max(furthest, abs(y - top.value))
            }
            try await Task.sleep(for: .milliseconds(16))
        }
        withExtendedLifetime(jump) {}
        XCTAssertTrue(table.visibleCells.contains { $0.frame.height > 80 }, "no row grew")
        return tops()[top.key].map { $0 - top.value }
    }

    func testTheTopMessageStays() async throws {
        let moved = try await growth(from: 1200, keeping: true)
        XCTAssertEqual(try XCTUnwrap(moved, "the top row has left the screen"), 0, accuracy: 1)
        XCTAssertLessThan(furthest, 2, "the top row jumped on the way")
    }

    /// The test's own check: without the hold, the rows that grow push it away.
    func testWithoutItTheTopMessageLeaves() async throws {
        let moved = try await growth(from: 1200, keeping: false)
        XCTAssertNil(moved)
    }

    /// New messages come and older ones load in the same moment.
    func testTheTopMessageStaysWhileRowsAreAdded() async throws {
        let added = Task {
            try await Task.sleep(for: .milliseconds(700))
            var snapshot = source.snapshot()
            snapshot.insertItems([Item("1001")], beforeItem: Item("0"))
            snapshot.appendItems([Item("2001"), Item("2003")])
            await source.apply(snapshot, animatingDifferences: false)
        }
        let moved = try await growth(from: 1200, keeping: true)
        try await added.value
        XCTAssertEqual(try XCTUnwrap(moved, "the top row has left the screen"), 0, accuracy: 1)
    }

    func testAtTheNewestMessageThatOneStays() async throws {
        let moved = try await growth(from: 0, keeping: true)
        XCTAssertNil(moved, "the rows above did not move up")
        XCTAssertEqual(table.contentOffset.y, 0, accuracy: 1)
    }
}
