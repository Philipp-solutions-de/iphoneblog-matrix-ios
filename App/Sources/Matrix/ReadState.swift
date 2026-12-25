// Where this account has read up to, per room timeline and per thread: one answer for @Mentions,
// Für dich, the Threads list, its badge and the thread rows (ios#412, plan hub#102, rules 1, 3, 5).
// Before, three pieces of code each compared receipts with their own cache and their own refresh
// moments (MentionsModel.withReadState, ChatThreadsListModel.readMark with ChatThreadSeen, and the
// paused OwnThreadsStore), so one thread could be read by one rule and unread by another.

import Combine
import Foundation
import IBChatKit

/// The timeline a receipt is for, as Matrix files it (MSC3771, Matrix 1.4).
public enum ReadThread: Hashable, Sendable {
    /// The room's own timeline ("main").
    case main
    /// A thread, by its root event.
    case thread(String)
    /// The unthreaded receipt: it covers the room's timeline and every thread up to its event.
    case unthreaded

    /// A thread root, or the room's timeline for nil.
    public init(root: String?) { self = root.map(ReadThread.thread) ?? .main }

    public init(_ scope: ChatNews.Scope) {
        self = switch scope {
        case .main: .main
        case .thread(let root): .thread(root)
        case .unthreaded: .unthreaded
        }
    }

    var name: String {
        switch self {
        case .main: "main"
        case .thread(let root): root
        case .unthreaded: "unthreaded"
        }
    }
}

/// **Read up to here**, `(room, thread) → time of the newest message read`, from this account's
/// read receipts (public or private, any device). Three things feed it:
///
/// - **Sync**: `refresh` reads the receipts the SDK's store holds (sync brings them, the web's and
///   other devices' too). An answer never moves the state back: a receipt never moves back on the
///   server, and a lookup that started before this device's own receipt answers with the old one.
/// - **This device's receipts, at once**: `sending` applies a receipt before the server has it, so
///   badges and lists follow without a reload; the sync brings the same receipt a moment later.
/// - **A failed receipt** (`failed`) puts the state back to what it was and says so.
///
/// A thread reads up to the newer of its own receipt and the unthreaded one; the room's timeline
/// the same with "main". Nothing else in the app compares receipts: it asks `isUnread`, and where
/// a room opens asks `readEvent`, the receipt's own event (ChatReadStart, ios#446). ChatKit's
/// thread lists and timelines reach it through `ChatKitReadState`, our own views (#two) directly.
///
/// Kept on disk per account as a cache, so a launch shows what was read before the lookups answer;
/// sign-out forgets every account's (`forgetAll`, ios#378).
@MainActor
public final class ReadState: ObservableObject {
    public static let shared = ReadState()

    /// Counts every change, so a list can follow (`$revision`).
    @Published public private(set) var revision = 0

    /// The signed-in account; the disk cache is its own.
    public private(set) var ownUserID = ""

    /// The event IDs of this account's receipts (read and private) in one room and timeline,
    /// from the SDK's store. Set at sign-in.
    var receipts: ((_ roomID: String, _ thread: ReadThread) async -> [String])?
    /// An event's server time, asked once per event and kept (`noteEventTime` fills it too).
    var eventTime: ((_ roomID: String, _ eventID: String) async -> Date?)?
    /// What to tell the reader when a receipt from "Gelesen" failed.
    public var failureNotice: ((String) -> Void)?

    /// "room|thread" → read up to.
    private var marks: [String: Date] = [:]
    /// "room|thread" → the event of the receipt that set the mark, where known (a sync answer;
    /// not this device's receipt before the sync, not the disk cache).
    private var events: [String: String] = [:]
    private var times: [String: Date] = [:]
    private let defaults: UserDefaults

    static let prefix = "chatkit.threadReceipt"
    /// The most marks kept on disk per account; the oldest go first.
    static let limit = 2000
    private var diskKey: String { "\(Self.prefix).\(ownUserID)" }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    static func key(_ roomID: String, _ thread: ReadThread) -> String { "\(roomID)|\(thread.name)" }

    // MARK: Account

    /// Sign-in: this account's receipts, through the SDK. The cache on disk is read as needed.
    public func signIn(userID: String,
                       receipts: @escaping (String, ReadThread) async -> [String],
                       eventTime: @escaping (String, String) async -> Date?) {
        if userID != ownUserID {
            marks = [:]
            events = [:]
            times = [:]
        }
        ownUserID = userID
        self.receipts = receipts
        self.eventTime = eventTime
        revision += 1
    }

    /// Sign-out: every account's marks go, in memory and on disk (the old device-wide cache too).
    public func forgetAll() {
        for stored in defaults.dictionaryRepresentation().keys where stored.hasPrefix(Self.prefix) {
            defaults.removeObject(forKey: stored)
        }
        marks = [:]
        events = [:]
        times = [:]
        ownUserID = ""
        receipts = nil
        eventTime = nil
        failureNotice = nil
        revision += 1
    }

    // MARK: Asking

    /// Read up to here in a room's timeline (`root` nil) or a thread: the newer of its own mark
    /// and the unthreaded one.
    public func readUpTo(roomID: String, root: String?) -> Date? {
        [mark(roomID, ReadThread(root: root)), mark(roomID, .unthreaded)].compactMap { $0 }.max()
    }

    /// A message of `date` in that timeline is unread: no receipt at or after it.
    public func isUnread(roomID: String, root: String?, date: Date) -> Bool {
        guard let read = readUpTo(roomID: roomID, root: root) else { return true }
        return date.timeIntervalSince1970 > read.timeIntervalSince1970
    }

    /// The event of the receipt a room's timeline (`root` nil) or a thread reads up to: of its own
    /// receipt and the unthreaded one, the newer's. Nil when that receipt's event is not known
    /// (no receipt, or only this device's before the sync brings it): `refresh` first.
    public func readEvent(roomID: String, root: String?) -> String? {
        let newest = [ReadThread(root: root), .unthreaded]
            .compactMap { thread in mark(roomID, thread).map { (key: Self.key(roomID, thread), date: $0) } }
            .max { $0.date < $1.date }
        return newest.flatMap { events[$0.key] }
    }

    /// One receipt alone, for the marks (ChatNewsStore): how far it reads, and its event where known.
    public func readUpTo(roomID: String, scope: ChatNews.Scope) -> (date: Date, event: String?)? {
        let thread = ReadThread(scope)
        return mark(roomID, thread).map { ($0, events[Self.key(roomID, thread)]) }
    }

    private func mark(_ roomID: String, _ thread: ReadThread) -> Date? {
        let key = Self.key(roomID, thread)
        if let known = marks[key] { return known }
        let stored = (defaults.dictionary(forKey: diskKey) as? [String: Double])?[key]
        return stored.map { Date(timeIntervalSince1970: $0) }
    }

    // MARK: Sync

    /// Reads the receipts the sync has brought for this timeline and the unthreaded one, and
    /// moves the marks forward to them.
    public func refresh(roomID: String, root: String?) async {
        for thread in [ReadThread(root: root), .unthreaded] {
            guard let receipts else { break }
            let account = ownUserID
            var best: (event: String, date: Date)?
            for eventID in await receipts(roomID, thread) {
                guard let time = await time(of: eventID, roomID: roomID) else { continue }
                if best.map({ time > $0.date }) ?? true { best = (eventID, time) }
            }
            // Signed out or another account meanwhile: the answer is not this account's.
            guard account == ownUserID, let best else { continue }
            moveForward(roomID, thread, to: best.date, event: best.event)
        }
    }

    /// A receipt known from elsewhere (a fetch that already looked): moves the mark forward only.
    public func merge(roomID: String, root: String?, _ date: Date?) {
        guard let date else { return }
        moveForward(roomID, ReadThread(root: root), to: date)
    }

    /// An event's server time already known (a page of thread replies, a mention), so a receipt
    /// on it needs no request.
    public func noteEventTime(_ eventID: String, _ date: Date) {
        times[eventID] = date
    }

    /// An event's server time where known, without asking.
    func knownDate(eventID: String) -> Date? { times[eventID] }

    /// An event's server time: known, or asked once (a delivered push's event, ReadPushes).
    public func eventDate(roomID: String, eventID: String) async -> Date? {
        await time(of: eventID, roomID: roomID)
    }

    private func time(of eventID: String, roomID: String) async -> Date? {
        if let known = times[eventID] { return known }
        guard let eventTime, let date = await eventTime(roomID, eventID) else { return nil }
        times[eventID] = date
        return date
    }

    // MARK: This device's receipts

    /// What to put back if a receipt fails.
    struct Pending: Equatable, Sendable {
        let key: String
        let previous: Date?
        var previousEvent: String?
        let roomID: String
        let thread: ReadThread
    }

    /// This device is sending a receipt up to a message of `upTo`: the timeline reads as read up
    /// to there at once. Call the result if the receipt failed (`failed`).
    @discardableResult
    public func sending(roomID: String, thread: ReadThread, upTo: Date) -> ChatReadUndo {
        let pending = begin(roomID: roomID, thread: thread, upTo: upTo)
        return { [weak self] notice in self?.failed(pending, notice: notice) }
    }

    /// The same for a thread root or the room's timeline (nil).
    @discardableResult
    public func sending(roomID: String, root: String?, upTo: Date) -> ChatReadUndo {
        sending(roomID: roomID, thread: ReadThread(root: root), upTo: upTo)
    }

    func begin(roomID: String, thread: ReadThread, upTo: Date) -> Pending {
        let key = Self.key(roomID, thread)
        let pending = Pending(key: key, previous: mark(roomID, thread), previousEvent: events[key], roomID: roomID, thread: thread)
        moveForward(roomID, thread, to: upTo)
        return pending
    }

    /// The receipt never reached the server: the mark goes back to what it was, even though that
    /// is older, so this device does not show read what the web and the other devices show
    /// unread (ios#379). `notice`: the text for the reader (nil for a receipt the reader did not
    /// ask for, which the next one replaces). Then the sync's own answer is asked again, in case
    /// a receipt from elsewhere moved it meanwhile.
    func failed(_ pending: Pending, notice: String? = nil) {
        set(pending.key, pending.previous, event: pending.previousEvent)
        if let notice { failureNotice?(notice) }
        let root: String? = if case .thread(let root) = pending.thread { root } else { nil }
        if pending.thread != .unthreaded {
            Task { await refresh(roomID: pending.roomID, root: root) }
        }
    }

    /// A receipt from an earlier run that the server refused: what it had set goes, and the sync's
    /// own answer is asked again.
    func forget(roomID: String, thread: ReadThread) {
        failed(Pending(key: Self.key(roomID, thread), previous: nil, roomID: roomID, thread: thread))
    }

    // MARK: Storage

    /// Moves a mark forward; `event` is the receipt's, when known. The sync's answer for a mark
    /// this device already set (the same time) only adds its event.
    private func moveForward(_ roomID: String, _ thread: ReadThread, to date: Date, event: String? = nil) {
        let key = Self.key(roomID, thread)
        if let known = mark(roomID, thread), known >= date {
            if known == date, let event, events[key] == nil { events[key] = event }
            return
        }
        set(key, date, event: event)
    }

    private func set(_ key: String, _ date: Date?, event: String? = nil) {
        marks[key] = date
        events[key] = event
        var all = defaults.dictionary(forKey: diskKey) as? [String: Double] ?? [:]
        all[key] = date?.timeIntervalSince1970
        if date == nil { marks.removeValue(forKey: key) }
        defaults.set(Self.pruned(all), forKey: diskKey)
        revision += 1
    }

    /// The newest `limit` marks of `all`, so the cache cannot grow without end.
    static func pruned(_ all: [String: Double], limit: Int = limit) -> [String: Double] {
        guard all.count > limit else { return all }
        return Dictionary(uniqueKeysWithValues: all.sorted { $0.value > $1.value }.prefix(limit).map { ($0.key, $0.value) })
    }
}

extension ReadState: ChatReadStateProviding {
    public var changes: AnyPublisher<Void, Never> {
        $revision.dropFirst().removeDuplicates().map { _ in () }.eraseToAnyPublisher()
    }
}
