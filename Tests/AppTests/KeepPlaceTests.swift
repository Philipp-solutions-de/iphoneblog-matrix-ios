import Combine
@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// Rows that grow while the reader looks at them (thread cards that come late, hub#198) leave the
/// top message on screen in its place (ChatPlace). The timeline's table with rows of its own.
@MainActor
final class KeepPlaceTests: XCTestCase {
    private final class Model: ObservableObject {
        var grown = false
        /// The one row that grows once more, a moment later.
        var late: Int?
    }

    private struct Row: View {
        @ObservedObject var model: Model
        let number: Int
        var body: some View {
            VStack(spacing: 0) {
                Text("\(number)").frame(height: 40)
                if model.grown, number.isMultiple(of: 2) { Color.red.frame(height: 50) }
                if model.late == number { Color.blue.frame(height: 30) }
            }
        }
    }

    private var window: UIWindow!
    private var table: ChatTimelineTable!
    private typealias Section = TimelineTableViewController.TimelineSection
    private typealias Item = TimelineItemIdentifier.UniqueID
    private var source: UITableViewDiffableDataSource<Section, Item>!
    private let model = Model()
    private var jump: ChatJump!
    /// Which row on screen grows later, counted from the bottom.
    private var late: Int?
    /// The furthest any frame would have shown the top row from its place while the rows grew;
    /// infinite when it was off the screen or on its way there in an animation.
    private var furthest: CGFloat = 0

    override func setUp() async throws {
        try await super.setUp()
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        // Clear of the status bar and the home bar: their insets came at any moment of a test,
        // wherever the window stood.
        table = ChatTimelineTable(frame: CGRect(x: 0, y: 100, width: 390, height: 700))
        table.transform = CGAffineTransform(scaleX: 1, y: -1)
        // The composer, as the timeline has it (TimelineTableViewController.applyBottomInset).
        table.contentInset.top = 62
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
        jump = nil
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
        jump = ChatJump(tableView: table) { _ in nil } bars: { (0, 0) }
        let before = tops(), top = try XCTUnwrap(before.filter { $0.value >= 0 }.min { $0.value < $1.value })
        model.grown = true
        // What each frame would show: the state after every commit of the run loop (Core
        // Animation commits at order 2,000,000), so no frame is missed, at any refresh rate.
        furthest = 0
        let watch = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue | CFRunLoopActivity.exit.rawValue, true, 2_000_001) { [self] _, _ in
            MainActor.assumeIsolated {
                let moving = table.visibleCells.contains { !($0.layer.animationKeys() ?? []).isEmpty }
                furthest = max(furthest, moving ? .infinity : tops()[top.key].map { abs($0 - top.value) } ?? .infinity)
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), watch, .commonModes)
        if !keeping { table.place.isTaken = { true } }
        model.objectWillChange.send()
        try await Task.sleep(for: .milliseconds(500))
        if let late {
            model.late = Int(try XCTUnwrap(source.itemIdentifier(for: IndexPath(row: XCTUnwrap(table.indexPathsForVisibleRows?.first).row + late, section: 0))).value)
            model.objectWillChange.send()
        }
        try await Task.sleep(for: .milliseconds(500))
        CFRunLoopRemoveObserver(CFRunLoopGetMain(), watch, .commonModes)
        XCTAssertTrue(table.visibleCells.contains { $0.frame.height > 80 }, "no row grew")
        return tops()[top.key].map { $0 - top.value }
    }

    func testTheTopMessageStays() async throws {
        let moved = try await growth(from: 1200, keeping: true)
        XCTAssertEqual(try XCTUnwrap(moved, "the top row has left the screen"), 0, accuracy: 1)
        XCTAssertLessThan(furthest, 2, "the top row jumped on the way")
    }

    /// A card's second line that comes later, below the top message: that one stays too.
    func testTheTopMessageStaysWhenARowGrowsLater() async throws {
        late = 2
        let moved = try await growth(from: 1200, keeping: true)
        XCTAssertEqual(try XCTUnwrap(moved, "the top row has left the screen"), 0, accuracy: 1)
        XCTAssertTrue(table.visibleCells.contains { abs($0.frame.height - 70) < 1 || $0.frame.height > 110 }, "no row grew later")
        XCTAssertLessThan(furthest, 2, "the top row jumped on the way")
    }

    /// The keyboard opens in the same moment and the table moves with it: that is no row's doing.
    func testAMoveOfTheTableStays() async throws {
        let moved = Task {
            try await Task.sleep(for: .milliseconds(700))
            table.contentOffset.y += 200
        }
        let by = try await growth(from: 1200, keeping: true)
        try await moved.value
        XCTAssertEqual(try XCTUnwrap(by, "the top row has left the screen"), 200, accuracy: 1)
    }

    /// The table moves to rows it has not measured yet: they get their real height in the same turn,
    /// and what it was sent to stays where it was sent.
    func testAMoveToRowsNotMeasuredYetStays() async throws {
        // On the way every row is measured as it is now; asked for later, the table gives that height
        // until the row is on screen again (ios#566), so asking changes nothing.
        for offset in stride(from: CGFloat(0), through: 3000, by: 300) {
            table.contentOffset.y = offset
            table.layoutIfNeeded()
        }
        jump = ChatJump(tableView: table) { _ in nil } bars: { (0, 0) }
        model.grown = true
        model.objectWillChange.send()
        try await Task.sleep(for: .milliseconds(500))
        // Two screens away: no row there has a cell, so every second one grows only as it comes.
        let goal = table.contentOffset.y - 1800
        let landing = try XCTUnwrap(table.indexPathsForRows(in: CGRect(x: 0, y: goal, width: 390, height: table.bounds.height)))
        XCTAssertFalse(landing.contains { table.cellForRow(at: $0) != nil }, "a row there has a cell already, the test shows nothing")
        let old = landing.map { table.rectForRow(at: $0).height }
        XCTAssertLessThan(try XCTUnwrap(old.max()), 80, "a row there has grown already, the test shows nothing: \(old)")
        // The topmost that starts on the screen after the move.
        let item = try XCTUnwrap(landing.last { table.rectForRow(at: $0).maxY <= goal + table.bounds.height }.flatMap(source.itemIdentifier))
        func top() throws -> CGFloat {
            table.contentOffset.y + table.bounds.height - table.rectForRow(at: try XCTUnwrap(source.indexPath(for: item))).maxY
        }
        table.contentOffset.y = goal
        let sent = try top()
        try await Task.sleep(for: .milliseconds(500))
        let new = table.visibleCells.map(\.frame.height)
        XCTAssertGreaterThan(new.filter { $0 > 80 }.count, 2, "the rows did not grow, the test shows nothing: \(old) -> \(new)")
        XCTAssertEqual(try top(), sent, accuracy: 1)
    }

    /// Rows are added and in the same turn the list is moved on purpose: the rows move nobody, the move stays.
    func testAMoveRightAfterRowsWereAddedStays() async throws {
        let moved = Task {
            try await Task.sleep(for: .milliseconds(700))
            var snapshot = source.snapshot()
            snapshot.insertItems([Item("1001"), Item("1002"), Item("1003")], beforeItem: Item("0"))
            snapshot.deleteItems([Item("5"), Item("7")])
            table.place.rowsChange { _ in source.apply(snapshot, animatingDifferences: false) }
            XCTAssertEqual(table.numberOfRows(inSection: 0), 101, "the rows are not there yet, the test shows nothing")
            table.contentOffset.y += 200
        }
        let by = try await growth(from: 1200, keeping: true)
        try await moved.value
        XCTAssertEqual(try XCTUnwrap(by, "the top row has left the screen"), 200, accuracy: 1)
    }

    /// The timeline puts its first unread message in its place (settleStart) and a row below grows
    /// in the same turn: the hold keeps the new place, it does not go back to the old one.
    func testAPlaceTheTimelineTakesStaysWhileARowGrows() async throws {
        let moved = Task {
            try await Task.sleep(for: .milliseconds(700))
            let row = try XCTUnwrap(table.indexPathsForVisibleRows?.first).row + 6
            model.late = Int(try XCTUnwrap(source.itemIdentifier(for: IndexPath(row: row, section: 0))).value)
            model.objectWillChange.send()
            table.contentOffset.y += 200
            table.place.take()
        }
        let by = try await growth(from: 1200, keeping: true)
        try await moved.value
        XCTAssertTrue(table.visibleCells.contains { abs($0.frame.height - 70) < 1 || $0.frame.height > 110 }, "no row grew later")
        XCTAssertEqual(try XCTUnwrap(by, "the top row has left the screen"), 200, accuracy: 1)
    }

    /// The test's own check: without the hold, the rows that grow push it away.
    func testWithoutItTheTopMessageLeaves() async throws {
        let moved = try await growth(from: 1200, keeping: false)
        XCTAssertNil(moved)
        XCTAssertEqual(furthest, .infinity, "the test sees no jump where there is one")
    }

    /// New messages come and older ones load in the same moment.
    func testTheTopMessageStaysWhileRowsAreAdded() async throws {
        let added = Task {
            try await Task.sleep(for: .milliseconds(700))
            var snapshot = source.snapshot()
            snapshot.insertItems([Item("1001")], beforeItem: Item("0"))
            snapshot.appendItems([Item("2001"), Item("2003")])
            table.place.rowsChange { _ in source.apply(snapshot, animatingDifferences: false) } // as the timeline does
        }
        let moved = try await growth(from: 1200, keeping: true)
        try await added.value
        XCTAssertEqual(try XCTUnwrap(moved, "the top row has left the screen"), 0, accuracy: 1)
        XCTAssertLessThan(furthest, 2, "the top row jumped on the way")
    }

    /// "Zum Ende springen" is under way as the cards come (ios#551, C22): the list arrives, and the
    /// hold does not stop it halfway.
    func testAJumpToTheEndArrivesThoughRowsGrowOnTheWay() async throws {
        table.layoutIfNeeded()
        table.contentOffset.y = 1200
        table.layoutIfNeeded()
        jump = ChatJump(tableView: table) { _ in nil } bars: { (0, 0) }
        jump.cancel()
        table.scrollToRow(at: IndexPath(row: 0, section: 0), at: .top, animated: true)
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertGreaterThan(table.contentOffset.y, 0, "still on its way")
        XCTAssertTrue(ChatJump.isScrolling, "the cards wait for it (ChatThreadRoots)")
        model.grown = true
        model.objectWillChange.send()
        // Until it is there, 5 s at most; then it stays there.
        for _ in 0..<100 where ChatJump.isScrolling { try await Task.sleep(for: .milliseconds(50)) }
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertEqual(table.contentOffset.y, -table.adjustedContentInset.top, accuracy: 1)
    }

    func testAtTheNewestMessageThatOneStays() async throws {
        let newest = -table.adjustedContentInset.top
        XCTAssertEqual(newest, -62)
        let moved = try await growth(from: newest, keeping: true)
        XCTAssertNil(moved, "the rows above did not move up")
        XCTAssertEqual(table.contentOffset.y, newest, accuracy: 1)
    }
}
