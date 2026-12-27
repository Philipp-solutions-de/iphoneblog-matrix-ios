@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// The connection banner has a place of its own above the input field (ios#610): when it comes and goes
/// the newest message stays right above it, and the text of a reader further up does not move. The
/// timeline's own table under a stand-in for the composer, in the block a room and a thread have.
@MainActor
final class ComposerNoticeTests: XCTestCase {
    private final class Store: TimelineViewModelType {
        override func process(viewAction: TimelineViewAction) { }

        func show(_ messages: Range<Int>) {
            for number in messages {
                let row = TextRoomTimelineItem(id: .event(uniqueID: .init("row-\(number)"), eventOrTransactionID: .eventID("$\(number)")),
                                               timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(number)), isOutgoing: false,
                                               isEditable: false, canBeRepliedTo: true, sender: .init(id: "@anna:example.org"),
                                               content: .init(body: "Nachricht \(number)" + (number.isMultiple(of: 3) ? "\nZeile\nZeile" : "")))
                state.timelineState.itemsDictionary[row.id.uniqueID] = .init(item: row, groupStyle: .single)
            }
        }
    }

    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    private final class Model: ObservableObject {
        @Published var isWeak = false
        @Published var isBeside = false
        /// The keyboard: it lifts the composer.
        @Published var keyboard: CGFloat = 0
    }

    private struct Banner: View {
        @ObservedObject var model: Model
        var body: some View {
            if model.isWeak { Color.orange.frame(height: 76) }
        }
    }

    private struct Screen: View {
        @ObservedObject var context: TimelineViewModelType.Context
        @ObservedObject var model: Model
        @State private var composerHeight: CGFloat = 0
        @State private var composerTop: CGFloat?

        var body: some View {
            TimelineView(timelineContext: context)
                .environment(\.chatTimelineBottomInset, composerHeight)
                .environment(\.chatComposerTop, composerTop)
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    Color.gray.frame(height: 53)
                        .padding(.top, 8)
                        .modifier(ChatComposerGround())
                        .modifier(ChatComposerNoticePlace())
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { composerTop = $0 }
                        .padding(.bottom, model.keyboard)
                }
                .environment(\.chatNoticeIsBeside, model.isBeside)
        }
    }

    private let model = Model()
    private var window: UIWindow!
    private var store: Store!
    private var table: UITableView!
    private var oldNotice: (() -> AnyView)!

    override func setUp() async throws {
        try await super.setUp()
        oldNotice = ChatComposerNotice.shared.view
        ChatComposerNotice.shared.view = { [model] in AnyView(Banner(model: model)) }
        let map = MapTilerConfiguration(baseURL: try XCTUnwrap(URL(string: "https://example.org")), apiKey: nil, lightStyleID: "", darkStyleID: "")
        store = Store(initialViewState: TimelineViewState(timelineKind: .live, allowedGalleryItemTypes: nil, roomID: "!notice:example.org",
                                                          timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                          hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                          linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                          emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                          bindings: .init(reactionsCollapsed: [:])))
        window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.rootViewController = UIHostingController(rootView: Screen(context: store.context, model: model))
        window.isHidden = false
        func find(_ view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap(find).first }
        try await until("the table") { find(window) != nil }
        table = try XCTUnwrap(find(window))
        store.show(0..<120)
        try await until("the messages") { table.numberOfSections > 1 && table.numberOfRows(inSection: 1) == 120 }
        try await until("the composer's inset") { table.contentInset.top >= 69 }
        try await wait()
    }

    override func tearDown() async throws {
        ChatComposerNotice.shared.view = oldNotice
        window.isHidden = true
        window.rootViewController = nil
        window = nil
        store = nil
        table = nil
        try await super.tearDown()
    }

    func testTheNewestMessageStaysAboveTheBanner() async throws {
        try await comesAndGoes(keyboard: 0) { try self.isAtTheEnd($0) }
    }

    func testTheNewestMessageStaysAboveTheBannerWithTheKeyboard() async throws {
        try await comesAndGoes(keyboard: 300) { try self.isAtTheEnd($0) }
    }

    func testTheTextFurtherUpDoesNotMove() async throws { try await furtherUp(keyboard: 0) }

    func testTheTextFurtherUpDoesNotMoveWithTheKeyboard() async throws { try await furtherUp(keyboard: 300) }

    /// The reader stands a little above the end while the banner is there. It goes, and the end is where they
    /// stand or below it: no gap stays between the newest message and the field.
    func testNoGapStaysUnderTheNewestMessage() async throws {
        let without = table.contentInset.top
        model.isWeak = true
        try await until("the banner's room") { abs(table.contentInset.top - without - 76) < 1 }
        try await wait()
        table.contentOffset.y = -table.adjustedContentInset.top + 38
        try await wait()
        model.isWeak = false
        try await until("the banner's room given back") { abs(table.contentInset.top - without) < 1 }
        try await wait()
        try isAtTheEnd("after the banner")
    }

    /// The iPad's thread beside its room has the banner; the room does not show it a second time.
    func testOnlyOneOfTwoInputFieldsHasTheBanner() async throws {
        let without = table.contentInset.top
        model.isBeside = true
        model.isWeak = true
        try await wait()
        XCTAssertEqual(table.contentInset.top, without, accuracy: 0.5)
        model.isBeside = false
        try await until("the banner in the room") { table.contentInset.top > without + 70 }
    }

    /// While an input field is on screen the banner above the tab bar is gone, and it comes back after.
    func testTheBannerAboveTheTabBarIsForPagesWithoutAnInputField() async throws {
        XCTAssertTrue(ChatComposerNotice.shared.isInPlace)
        window.rootViewController = UIViewController()
        try await until("the place above the tab bar") { !ChatComposerNotice.shared.isInPlace }
    }

    /// A thread slides over its room: the one appears before the other is gone.
    func testOneInputFieldAfterTheOther() {
        let notice = ChatComposerNotice(), room = UUID(), thread = UUID()
        XCTAssertFalse(notice.isInPlace)
        notice.appeared(room)
        notice.appeared(thread)
        notice.disappeared(room)
        XCTAssertTrue(notice.isInPlace)
        notice.appeared(room)
        notice.appeared(room)
        notice.disappeared(thread)
        XCTAssertTrue(notice.isInPlace)
        notice.disappeared(room)
        XCTAssertFalse(notice.isInPlace)
    }

    // MARK: - Helpers

    private func comesAndGoes(keyboard: CGFloat, _ check: (String) throws -> Void) async throws {
        model.keyboard = keyboard
        try await wait()
        let without = table.contentInset.top
        try check("before")
        model.isWeak = true
        try await until("the banner's room") { abs(table.contentInset.top - without - 76) < 1 }
        try await wait()
        try check("with the banner")
        model.isWeak = false
        try await until("the banner's room given back") { abs(table.contentInset.top - without) < 1 }
        try await wait()
        try check("after the banner")
    }

    private func furtherUp(keyboard: CGFloat) async throws {
        table.contentOffset.y = 1500
        try await wait()
        let number = try XCTUnwrap(shown().dropFirst(3).first), place = try XCTUnwrap(top(of: number))
        // The keyboard may move the list as it opens; what counts is the banner.
        model.keyboard = keyboard
        try await wait()
        let start = keyboard == 0 ? place : try XCTUnwrap(top(of: number))
        try await comesAndGoes(keyboard: keyboard) { when in
            XCTAssertEqual(try XCTUnwrap(self.top(of: number), "gone \(when)"), start, accuracy: 1, when)
        }
    }

    /// The newest message ends where the block of banner and composer begins.
    private func isAtTheEnd(_ when: String) throws {
        table.layoutIfNeeded()
        let cell = try XCTUnwrap(table.visibleCells.first { ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$119" }, "the newest message is gone \(when)")
        let end = cell.convert(cell.bounds, to: window).maxY, list = table.convert(table.bounds, to: window).maxY
        XCTAssertEqual(end, list - table.contentInset.top, accuracy: 2, when)
    }

    private func shown() -> [Int] {
        table.visibleCells.compactMap { ($0 as? TimelineItemCell)?.item?.identifier.eventID.flatMap { Int($0.dropFirst()) } }.sorted()
    }

    private func top(of number: Int) -> CGFloat? {
        table.layoutIfNeeded()
        return table.visibleCells.first { ($0 as? TimelineItemCell)?.item?.identifier.eventID == "$\(number)" }
            .map { $0.convert($0.bounds, to: window).minY }
    }

    private func wait(_ seconds: Double = 0.5) async throws { try await Task.sleep(for: .seconds(seconds)) }

    private func until(_ what: String, line: UInt = #line, _ isThere: () -> Bool) async throws {
        let clock = ContinuousClock(), start = clock.now
        while !isThere(), clock.now - start < .seconds(10) { try await wait(0.05) }
        XCTAssertTrue(isThere(), "after 10 s still not: \(what)", line: line)
    }
}
