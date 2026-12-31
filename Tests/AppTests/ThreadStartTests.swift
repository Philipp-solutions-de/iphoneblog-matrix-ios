import Combine
@testable import IBChatKit
import MatrixRustSDK
import XCTest

/// A thread that was loaded to its start and that the SDK then cuts: after a sync with a gap it keeps only what
/// came after the gap. The start is not reached any more, so the list has to ask for older replies again.
@MainActor
final class ThreadStartTests: XCTestCase {
    private var sdk: FakeTimeline!
    private var proxy: TimelineProxy!
    private var cancellables: Set<AnyCancellable> = []

    override func setUp() async throws {
        try await super.setUp()
        sdk = FakeTimeline(noHandle: .init())
        proxy = TimelineProxy(timeline: sdk, kind: .thread(rootEventID: "$1"))
        await proxy.subscribeForUpdates()
        proxy.timelineItemProvider.updatePublisher.sink { _ in }.store(in: &cancellables)
        await wait("nobody listens") { self.sdk.listener != nil }
        send([.reset(values: posts(1...9))])
        await wait("the posts are not there") { self.count == 9 }
        _ = await proxy.paginateBackwards(requestSize: 20)
        await wait("the start is not reached") { self.state == .endReached }
    }

    override func tearDown() async throws {
        cancellables = []
        proxy = nil
        sdk = nil
        try await super.tearDown()
    }

    /// New replies come in the same step.
    func testOnlyTheNewestRepliesAreLeft() async {
        send([.clear, .append(values: posts(10...11))])
        await wait("nobody asks for the older replies") { self.state == .idle }
        XCTAssertEqual(count, 2)
    }

    /// A post on its way stays, and the others go one by one.
    func testOnlyAPostOnItsWayIsLeft() async {
        send([.pushBack(value: FakeItem(nil))])
        await wait("the post is not there") { self.count == 10 }
        send((0..<9).map { _ in .popFront })
        await wait("nobody asks for the older replies") { self.state == .idle }
    }

    /// A new reply changes nothing about the start.
    func testANewReplyAsksForNothing() async {
        send([.pushBack(value: FakeItem(10))])
        await wait("the reply is not there") { self.count == 10 }
        XCTAssertEqual(state, .endReached)
    }

    private var count: Int { proxy.timelineItemProvider.itemProxies.count }
    private var state: PaginationState { proxy.timelineItemProvider.paginationState.backward }
    private func posts(_ numbers: ClosedRange<Int>) -> [TimelineItem] { numbers.map { FakeItem($0) } }
    private func send(_ diffs: [TimelineDiff]) { sdk.listener?.onUpdate(diff: diffs) }

    private func wait(_ message: String, line: UInt = #line, until isDone: () -> Bool) async {
        for _ in 0..<200 where !isDone() { try? await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isDone(), message, line: line)
    }
}

private final class FakeTimeline: Timeline, @unchecked Sendable {
    var listener: TimelineListener?

    override func addListener(listener: TimelineListener) async -> TaskHandle {
        self.listener = listener
        return FakeHandle(noHandle: .init())
    }

    override func paginateBackwards(numEvents: UInt16) async throws -> Bool { true }
    override func fetchMembers() async { }
    override func subscribeToFullyReadEventId(listener: FullyReadEventIdListener) -> TaskHandle { FakeHandle(noHandle: .init()) }
}

private final class FakeHandle: TaskHandle, @unchecked Sendable {
    override func cancel() { }
}

/// Post `number`; nil: one on its way.
private final class FakeItem: TimelineItem, @unchecked Sendable {
    private let number: Int?

    init(_ number: Int?) {
        self.number = number
        super.init(noHandle: .init())
    }

    required init(unsafeFromHandle handle: UInt64) { fatalError("not used") }

    override func uniqueId() -> TimelineUniqueId { .init(id: number.map { "row \($0)" } ?? "on its way") }
    override func asVirtual() -> VirtualTimelineItem? { nil }
    override func asEvent() -> EventTimelineItem? {
        EventTimelineItem(isRemote: number != nil, eventOrTransactionId: number.map { .eventId(eventId: "$\($0)") } ?? .transactionId(transactionId: "t"),
                          sender: "@anna:test", senderProfile: .pending, forwarder: nil, forwarderProfile: nil, isOwn: number == nil, isEditable: false,
                          content: .callInvite, reactions: [], eventTypeRaw: nil, timestamp: Timestamp(number ?? 999) * 1000,
                          localSendState: nil, editSendState: nil, redactionSendState: nil, redactionReason: nil, localCreatedAt: nil,
                          readReceipts: [:], origin: nil, canBeRepliedTo: true, lazyProvider: LazyTimelineItemProvider(noHandle: .init()))
    }
}
