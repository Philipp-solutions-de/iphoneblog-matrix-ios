@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// A search, no test of every run (hub#251): what happens to a room's list in random order, and whether a
/// message is in sight once all is quiet. LIST_SEARCH_SECONDS says for how long; LIST_SEARCH_SEED begins there.
@MainActor
final class ListSearchTests: XCTestCase {
    private static let room = "!suche:example.org"

    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    @Observable final class Bars {
        var top: CGFloat = 113
        var bottom: CGFloat = 100
        var composer: CGFloat? = 729
    }

    private final class Store: TimelineViewModelType {
        private(set) var goesLive = false
        override func process(viewAction: TimelineViewAction) {
            switch viewAction {
            case .hasSwitchedTimeline: state.timelineState.isSwitchingTimelines = false
            case .scrolledToFocussedItem: state.timelineState.focussedEvent?.appearance = .hasAppeared
            case .focusLive: goesLive = true
            default: break
            }
        }

        func show(_ numbers: ClosedRange<Int>?, long: Set<Int>, loading: Bool) {
            var rows: [RoomTimelineItemProtocol] = (numbers.map(Array.init) ?? []).map { number in
                TextRoomTimelineItem(id: .event(uniqueID: .init("row-\(number)"), eventOrTransactionID: .eventID("$\(number)")),
                                     timestamp: Date(timeIntervalSince1970: 1_800_000_000 + Double(number)), isOutgoing: false,
                                     isEditable: false, canBeRepliedTo: true, sender: .init(id: "@anna:example.org"),
                                     content: .init(body: "Zeile \(number)" + (long.contains(number) ? String(repeating: " und noch viel mehr Text", count: 30) : "")))
            }
            if loading { rows.insert(PaginationIndicatorRoomTimelineItem(position: .start), at: 0) }
            state.timelineState.itemsDictionary = .init(uniqueKeysWithValues: rows.map { ($0.id.uniqueID, .init(item: $0, groupStyle: .single)) })
        }

        func turn(live: Bool, focus: String?, animated: Bool) {
            goesLive = false
            state.timelineState.isSwitchingTimelines = true
            state.timelineState.isLive = live
            state.timelineState.focussedEvent = focus.map { .init(eventID: $0, appearance: animated ? .animated : .immediate) }
        }

        func pages(_ backward: PaginationState, _ forward: PaginationState) {
            state.timelineState.paginationState = .init(backward: backward, forward: forward)
        }
        var isLive: Bool { state.timelineState.isLive }
    }

    private struct NoEmoji: EmojiProviderProtocol {
        func categories(searchString: String?) async -> [EmojiCategory] { [] }
        func frequentlyUsedSystemEmojis() -> [String] { [] }
        func markEmojiAsFrequentlyUsed(_ emoji: String) { }
    }

    private struct Timeline: View {
        let context: TimelineViewModel.Context, bars: Bars
        var body: some View {
            TimelineViewRepresentable().environmentObject(context).ignoresSafeArea()
                .environment(\.chatTimelineTopInset, bars.top).environment(\.chatTimelineBottomInset, bars.bottom)
                .environment(\.chatComposerTop, bars.composer)
        }
    }

    private func table(in view: UIView) -> UITableView? { view as? UITableView ?? view.subviews.lazy.compactMap { self.table(in: $0) }.first }

    /// - Returns: what was done and where the list stands, when no message is in sight at the end.
    private func one(_ seed: UInt64) async throws -> String? {
        var dice = Dice(state: seed)
        let map = MapTilerConfiguration(baseURL: try XCTUnwrap(URL(string: "https://example.org")), apiKey: nil, lightStyleID: "", darkStyleID: "")
        let store = Store(initialViewState: TimelineViewState(timelineKind: .live, allowedGalleryItemTypes: nil, roomID: Self.room,
                                                              timelineState: TimelineState(), ownUserID: "@me:example.org",
                                                              hideTimelineMedia: false, isViewSourceEnabled: false, areThreadsEnabled: true,
                                                              linkPreviewsEnabled: false, jumpToReadMarkerEnabled: false, hasPredecessor: false,
                                                              emojiProvider: NoEmoji(), mapTilerConfiguration: map,
                                                              bindings: .init(reactionsCollapsed: [:])))
        let bars = Bars(), scene = try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene)
        var window: UIWindow? = UIWindow(windowScene: scene)
        let full = try XCTUnwrap(window).bounds
        let rest = (top: CGFloat(113), bottom: CGFloat(100), composer: full.height - 145)
        bars.composer = Bool.random(using: &dice) ? nil : rest.composer
        if Bool.random(using: &dice) { bars.bottom = 0 }
        var range: ClosedRange<Int>? = Bool.random(using: &dice) ? nil : 500...(500 + Int.random(in: 0...60, using: &dice))
        var long = Set((0..<40).map { _ in Int.random(in: 300...700, using: &dice) }), loading = Bool.random(using: &dice), done: [String] = []
        store.pages(.idle, .endReached)
        store.show(range, long: long, loading: loading)
        done.append("open \(range.map { "\($0)" } ?? "empty") loading \(loading) composer \(bars.composer.map { "\(Int($0))" } ?? "-") bottom \(Int(bars.bottom))")
        window?.rootViewController = UIHostingController(rootView: Timeline(context: store.context, bars: bars))
        window?.isHidden = false
        func pause() async { try? await Task.sleep(for: .milliseconds([0, 1, 8, 17, 40, 120, 320].randomElement(using: &dice)!)) }
        await pause()

        for _ in 0..<Int.random(in: 3...14, using: &dice) {
            let list = window.flatMap { table(in: $0) }
            switch Int.random(in: 0...13, using: &dice) {
            case 0, 1:
                let more = Int.random(in: 1...60, using: &dice)
                range = range.map { ($0.lowerBound - more)...$0.upperBound } ?? 500...(500 + more)
                done.append("older \(more)")
            case 2, 3:
                let more = Int.random(in: 1...12, using: &dice)
                range = range.map { $0.lowerBound...($0.upperBound + more) } ?? 500...(500 + more)
                done.append("newer \(more)")
            case 4: // a gap in the sync: what the device had goes, the newest page comes
                let last = (range?.upperBound ?? 500) + Int.random(in: 0...80, using: &dice)
                range = Bool.random(using: &dice) ? nil : (last - Int.random(in: 0...20, using: &dice))...last
                done.append("renewed \(range.map { "\($0)" } ?? "empty")")
            case 5:
                if let range { long.formSymmetricDifference((0..<6).map { _ in Int.random(in: range, using: &dice) }) }
                done.append("heights")
            case 6:
                let places: [CGFloat?] = [nil, 0, 120, rest.composer - 300, rest.composer, full.height, 2000]
                bars.composer = places[Int.random(in: 0..<places.count, using: &dice)]
                done.append("composer \(bars.composer.map { "\(Int($0))" } ?? "-")")
            case 7:
                bars.bottom = [0, 60, 100, 400].randomElement(using: &dice)!
                done.append("bottom \(Int(bars.bottom))")
            case 8:
                loading.toggle()
                store.pages(loading ? .paginating : [.idle, .endReached].randomElement(using: &dice)!, .endReached)
                done.append("loading \(loading)")
            case 9: // around a message
                let first = Int.random(in: 300...600, using: &dice), size = Int.random(in: 0...100, using: &dice)
                range = first...(first + size)
                let focus = Int.random(in: (first - 3)...(first + size + 3), using: &dice), animated = Bool.random(using: &dice)
                store.turn(live: false, focus: "$\(focus)", animated: animated)
                store.pages(.idle, Bool.random(using: &dice) ? .endReached : .idle)
                done.append("around \(focus) in \(first)...\(first + size) animated \(animated)")
            case 10:
                store.turn(live: true, focus: nil, animated: false)
                range = 500...(500 + Int.random(in: 0...60, using: &dice))
                done.append("live \(range!)")
            case 11:
                if let list, list.contentSize.height > 0 {
                    let lowest = -list.adjustedContentInset.top, highest = max(lowest, list.contentSize.height - list.bounds.height + list.adjustedContentInset.bottom)
                    let goal = CGFloat.random(in: lowest...highest, using: &dice), animated = Bool.random(using: &dice)
                    list.setContentOffset(CGPoint(x: 0, y: goal), animated: animated)
                    done.append("scroll \(Int(goal)) animated \(animated)")
                }
            case 12:
                let height = Bool.random(using: &dice) ? full.height : CGFloat.random(in: 300...full.height, using: &dice)
                window?.frame.size.height = height
                done.append("height \(Int(height))")
            default:
                window?.isHidden.toggle()
                done.append("hidden \(window?.isHidden ?? true)")
            }
            store.show(range, long: long, loading: loading)
            await pause()
        }

        // Quiet: the bars where they belong, and messages there.
        window?.frame = full
        window?.isHidden = false
        bars.top = rest.top
        bars.bottom = rest.bottom
        bars.composer = rest.composer
        if range == nil { range = 500...540 }
        store.pages(.idle, .endReached)
        store.show(range, long: long, loading: loading)
        try? await Task.sleep(for: .milliseconds(700))
        if store.goesLive, !store.isLive {
            store.turn(live: true, focus: nil, animated: false)
            store.show(range, long: long, loading: loading)
            done.append("went live")
            try? await Task.sleep(for: .milliseconds(500))
        }
        defer { window?.isHidden = true; window?.rootViewController = nil; window = nil }
        let list = try XCTUnwrap(window.flatMap { table(in: $0) })
        let shown = CGRect(x: 0, y: rest.top, width: full.width, height: rest.composer - rest.top)
        let part = list.visibleCells.filter { $0 is TimelineItemCell && ($0 as? TimelineItemCell)?.item?.identifier.eventID != nil }
            .map { $0.convert($0.bounds, to: nil).intersection(shown) }.filter { !$0.isNull && $0.height >= 5 }.reduce(0) { $0 + $1.height }
        guard part < 5 else { return nil }
        return "seed \(seed): \(range!.count) messages, live \(store.isLive), rows \(list.numberOfSections > 1 ? list.numberOfRows(inSection: 1) : -1), "
            + "content \(Int(list.contentSize.height)), offset \(Int(list.contentOffset.y)), inset \(Int(list.contentInset.top))/\(Int(list.contentInset.bottom)), "
            + "adjusted \(Int(list.adjustedContentInset.top))/\(Int(list.adjustedContentInset.bottom)), frame \(list.frame), cells \(list.visibleCells.count); " + done.joined(separator: " | ")
    }

    func testRandomOrders() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let seconds = env["LIST_SEARCH_SECONDS"].flatMap(Double.init) else { throw XCTSkip("a search, only when asked (LIST_SEARCH_SECONDS)") }
        var seed = env["LIST_SEARCH_SEED"].flatMap(UInt64.init) ?? 1, tried = 0, found: [String] = []
        let start = ContinuousClock.now
        while start.duration(to: .now) < .seconds(seconds), found.count < 25 {
            if let white = try await one(seed) { found.append(white); print("LISTSEARCH \(white)") }
            tried += 1
            seed += 1
        }
        print("LISTSEARCH tried \(tried), white \(found.count)")
        XCTAssertTrue(found.isEmpty, "\(found.count) of \(tried) orders leave the room white; first: \(found.first ?? "")")
    }
}
