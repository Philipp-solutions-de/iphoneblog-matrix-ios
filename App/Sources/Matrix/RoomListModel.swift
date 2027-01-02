import Combine
import Foundation
import MatrixRustSDK

/// One row in the channel list.
struct RoomSummary: Identifiable, Equatable {
    let id: String
    var name: String
    var isDirect: Bool
    /// Messages since the last read marker: the SDK's count, or, where the newest event is no
    /// room message, the server's answer (HiddenNews, hub#148). The answer holds until a message
    /// newer than it arrives; the SDK sees that one.
    var unreadMessages: Int {
        guard let checked = checkedUnread else { return sdkUnread }
        return (lastActivity ?? 0) <= checked.upTo ? checked.count : max(sdkUnread, checked.count)
    }
    var sdkUnread = 0
    var checkedUnread: CheckedUnread?
    /// The unread messages by the server's answer, and the time (ms) of the newest event in it.
    struct CheckedUnread: Equatable {
        let count: Int
        let upTo: UInt64
    }
    /// Mentions of me since the last read marker. The SDK counts them in the few last events it
    /// holds for a room, so a mention with six or more messages after it drops out; the server's
    /// notification list (as @Mentions reads it) sees them all, and the larger count wins.
    var unreadMentions: Int { max(sdkMentions, serverMentions) }
    var sdkMentions = 0
    var serverMentions = 0
    var isMarkedUnread = false
    /// The newest message: when (ms), who, what. "Gerade aktiv" on the #one hub sorts and shows them.
    var lastActivity: UInt64?
    var lastSender: String?
    var lastSenderID: String?
    var lastLine: String?
}

/// Mirrors the SDK's room list into something SwiftUI can draw.
/// The SDK sends diffs (append, insert, remove, ...); we apply them to `sdkRooms`
/// and rebuild the summaries.
@MainActor
final class RoomListModel: ObservableObject {
    @Published private(set) var rooms: [RoomSummary] = []
    @Published private(set) var hasLoaded = false

    /// Rooms the #one-Chat tab leaves out (the Blog room has its own tab).
    var hidden: Set<String> = []
    /// The #one space's children: the channels #one-Chat shows.
    @Published var channelIDs: Set<String> = []
    /// Rooms marked "ungelesen" (RoomMarks): told what the sync says, and each row shows its answer.
    var marks: RoomMarks? {
        didSet {
            marksWatch = marks?.$marked.dropFirst().sink { [weak self] marked in
                guard let self else { return }
                let merged = Self.withMarks(rooms, marked)
                if merged != rooms { rooms = merged }
            }
        }
    }
    private var marksWatch: AnyCancellable?
    /// Unread mentions per room from the server (MentionsModel), merged into each row.
    var serverMentions: [String: Int] = [:] {
        didSet {
            guard serverMentions != oldValue else { return }
            let merged = Self.withServerMentions(rooms, serverMentions)
            if merged != rooms { rooms = merged }
        }
    }
    /// Unread messages per room by the server's answer (HiddenNewsFinder), merged into each row.
    var checkedUnread: [String: RoomSummary.CheckedUnread] = [:] {
        didSet {
            guard checkedUnread != oldValue else { return }
            let merged = Self.withCheckedUnread(rooms, checkedUnread)
            if merged != rooms { rooms = merged }
        }
    }
    /// After every update from the SDK, changed rows or not.
    var onUpdate: (() -> Void)?
    /// The same for the marks (SessionNews).
    let updates = PassthroughSubject<Void, Never>()
    var channels: [RoomSummary] { rooms.filter { !$0.isDirect && !hidden.contains($0.id) && channelIDs.contains($0.id) } }
    var withMentions: [RoomSummary] { rooms.filter { $0.unreadMentions > 0 && !hidden.contains($0.id) } }

    private var sdkRooms: [Room] = []
    private var entries: RoomListEntriesWithDynamicAdaptersResult?
    private var entriesHandle: TaskHandle?
    private var roomList: RoomList?
    private var consumer: Task<Void, Never>?

    func attach(to service: RoomListService) async throws {
        let list = try await service.allRooms()
        roomList = list
        // The SDK calls the listener on its own threads. An AsyncStream keeps the diffs in
        // order and applies them one batch at a time.
        let (stream, continuation) = AsyncStream.makeStream(of: [RoomListEntriesUpdate].self)
        consumer = Task { [weak self] in
            for await updates in stream {
                await self?.apply(updates)
            }
        }
        let result = list.entriesWithDynamicAdapters(pageSize: 500, listener: EntriesListener { updates in
            continuation.yield(updates)
        })
        entries = result
        entriesHandle = result.entriesStream()
        // Joined rooms only; spaces are not part of this app.
        _ = result.controller().setFilter(kind: .all(filters: [.joined, .nonSpace]))
    }

    /// The rows with the server's mention counts: a room it does not name has none.
    nonisolated static func withServerMentions(_ rooms: [RoomSummary], _ mentions: [String: Int]) -> [RoomSummary] {
        rooms.map { room in
            var room = room
            room.serverMentions = mentions[room.id] ?? 0
            return room
        }
    }

    /// The rows with the server's answers: a room without one goes by the SDK's count.
    nonisolated static func withCheckedUnread(_ rooms: [RoomSummary], _ unread: [String: RoomSummary.CheckedUnread]) -> [RoomSummary] {
        rooms.map { room in
            var room = room
            room.checkedUnread = unread[room.id]
            return room
        }
    }

    nonisolated static func withMarks(_ rooms: [RoomSummary], _ marked: Set<String>) -> [RoomSummary] {
        rooms.map { room in
            var room = room
            room.isMarkedUnread = marked.contains(room.id)
            return room
        }
    }

    private func apply(_ updates: [RoomListEntriesUpdate]) async {
        for update in updates {
            switch update {
            case .append(let values): sdkRooms.append(contentsOf: values)
            case .clear: sdkRooms.removeAll()
            case .pushFront(let value): sdkRooms.insert(value, at: 0)
            case .pushBack(let value): sdkRooms.append(value)
            case .popFront: if !sdkRooms.isEmpty { sdkRooms.removeFirst() }
            case .popBack: if !sdkRooms.isEmpty { sdkRooms.removeLast() }
            case .insert(let index, let value): sdkRooms.insert(value, at: min(Int(index), sdkRooms.count))
            case .set(let index, let value): if Int(index) < sdkRooms.count { sdkRooms[Int(index)] = value }
            case .remove(let index): if Int(index) < sdkRooms.count { sdkRooms.remove(at: Int(index)) }
            case .truncate(let length): sdkRooms = Array(sdkRooms.prefix(Int(length)))
            case .reset(let values): sdkRooms = values
            }
        }
        var summaries: [RoomSummary] = []
        for room in sdkRooms {
            var summary = RoomSummary(id: room.id(), name: room.displayName() ?? room.id(), isDirect: await room.isDirect())
            if let info = try? await room.roomInfo() {
                summary.isDirect = info.isDirect
                summary.sdkUnread = Int(info.numUnreadMessages)
                summary.sdkMentions = Int(info.numUnreadMentions)
                summary.isMarkedUnread = info.isMarkedUnread
            }
            if case let .remote(timestamp, sender, _, profile, content) = await room.latestEvent() {
                summary.lastActivity = timestamp
                summary.lastSenderID = sender
                if case let .ready(displayName, _, _, _, _) = profile { summary.lastSender = displayName }
                let deleted = DeletedAccountsStore.shared.accounts
                summary.lastSender = DeletedAccounts.shownName(sender, given: summary.lastSender, deleted: deleted)
                if case let .msgLike(like) = content, case let .message(message) = like.kind {
                    summary.lastLine = message.body.split(separator: "\n").first.map(String.init)
                } else if case let .msgLike(like) = content, case .redacted = like.kind, deleted.contains(sender) {
                    // The latest event carries no redaction reason: a deleted account's redacted
                    // message is one the bot erased.
                    summary.lastLine = DeletedAccounts.placeholder
                }
            }
            summaries.append(summary)
        }
        publish(summaries)
    }

    /// The rows go out, with the counts that come from elsewhere merged in.
    func publish(_ rows: [RoomSummary]) {
        // Both merged counts last, with no await before the rows go out: they can arrive while the
        // rooms above are read, and rows built with the older counts would take the mention's
        // bubble away again until the next change (hub#148).
        var summaries = Self.withCheckedUnread(Self.withServerMentions(rows, serverMentions), checkedUnread)
        if let marks {
            marks.sync(Dictionary(rows.map { ($0.id, $0.isMarkedUnread) }, uniquingKeysWith: { $1 }))
            summaries = Self.withMarks(summaries, marks.marked)
        }
        // Publish only a real change: every publish re-renders the tab bar and wakes @Mentions
        // and the membership check (perf review, 2026-11-16).
        if summaries != rooms { rooms = summaries }
        hasLoaded = true
        onUpdate?()
        updates.send()
    }
}

private final class EntriesListener: RoomListEntriesListener, @unchecked Sendable {
    let onChange: ([RoomListEntriesUpdate]) -> Void
    init(_ onChange: @escaping ([RoomListEntriesUpdate]) -> Void) { self.onChange = onChange }
    func onUpdate(roomEntriesUpdate: [RoomListEntriesUpdate]) { onChange(roomEntriesUpdate) }
}
