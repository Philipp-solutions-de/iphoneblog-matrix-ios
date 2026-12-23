import Combine
import Foundation
import OSLog

/// Threads marked "ungelesen" (iOS #280), the same flag the web chat sets (chat-web#84,
/// src/markunread.ts). A read receipt cannot move back, so "ungelesen" is a flag beside the
/// receipts, in the room's account data, so every device of the account sees it:
///
///     type     de.iphoneblog.marked_unread_threads
///     content  { "roots": ["$root", …] }   newest flag last, at most 200; other keys stay
///
/// (A room's own flag is Matrix's m.marked_unread; the SDK reads and writes that one.)
///
/// "Als gelesen markieren", opening the thread and "Alle gelesen" take the flag away. The Rust
/// SDK has no call for a room's custom account data, so the flags go over the client API. They are
/// read when "Für dich" or the Threads list shows and when the app comes back to the front.
@MainActor
final class ThreadMarks: ObservableObject {
    static let eventType = "de.iphoneblog.marked_unread_threads"
    /// Beyond this many per room, the oldest flags drop off (the web's MAX_MARKED_THREADS).
    static let maxPerRoom = 200

    /// `roomID|rootEventID` of every flagged thread in the rooms watched.
    @Published private(set) var marked: Set<String> = []

    /// What the flags need of the signed-in account; a test gives its own.
    struct Account {
        let userID: String
        let api: @MainActor (_ method: String, _ path: String, _ body: Data?) async throws -> Data
        /// Tells the reader that something failed.
        let notice: @MainActor (String) -> Void
    }

    private var account: Account?
    /// Tells the account's other devices (C43).
    var hint: ReadHint?
    /// Each room's content as last read or written, so a write keeps keys we do not know.
    private var contents: [String: [String: Any]] = [:]
    /// The rooms whose flags matter: where "Für dich" and the Threads list have threads.
    private var rooms: Set<String> = []
    private var lastLoad: Date?
    private var loading: Task<Void, Never>?
    private var watches = Set<AnyCancellable>()
    private let log = Logger(subsystem: Brand.bundleID, category: "thread-marks")

    static func key(_ roomID: String, _ root: String) -> String { roomID + "|" + root }

    func isMarked(roomID: String, root: String) -> Bool { marked.contains(Self.key(roomID, root)) }

    func attach(to session: ChatSession) {
        attach(Account(userID: session.userID, api: { [weak session] method, path, body in
            guard let session else { throw URLError(.cancelled) }
            return try await session.api(method, path, body: body)
        }, notice: { [weak session] in session?.router.notice = $0 }))
        // The views flag, clear and re-read through the session (ChatHost.markThread, ios#401).
        $marked.removeDuplicates()
            .sink { marked in for screens in ChatScreens.all { screens.setThreadMarks(marked) } }
            .store(in: &watches)
    }

    func attach(_ account: Account) { self.account = account }

    // MARK: Rules (the web's markunread.ts)

    /// The flagged roots in a room's content; junk is no flag. Each root once, in order.
    nonisolated static func roots(_ content: [String: Any]?) -> [String] {
        guard let list = content?["roots"] as? [Any] else { return [] }
        var seen = Set<String>()
        return list.compactMap { $0 as? String }.filter { $0.hasPrefix("$") && seen.insert($0).inserted }
    }

    /// The room's content after flagging or clearing one root; other keys stay. The newest flag
    /// is last; past the limit the oldest drop off.
    nonisolated static func setting(_ content: [String: Any]?, root: String, marked: Bool) -> [String: Any] {
        var roots = roots(content).filter { $0 != root }
        if marked { roots = Array((roots + [root]).suffix(maxPerRoom)) }
        var result = content ?? [:]
        result["roots"] = roots
        return result
    }

    // MARK: Reading

    /// Adds rooms to read the flags of; new ones are read at once.
    func watch(_ roomIDs: Set<String>) {
        let new = roomIDs.subtracting(rooms)
        guard !new.isEmpty else { return }
        rooms.formUnion(new)
        reload(force: true)
    }

    /// Reads the flags of every watched room again: at most every 10 seconds unless forced (the
    /// web may have set one since).
    func reload(force: Bool = false) {
        if !force, let lastLoad, Date().timeIntervalSince(lastLoad) < 10 { return }
        if loading != nil { if force { again = true }; return }
        lastLoad = Date()
        loading = Task { [weak self] in
            await self?.load()
            guard let self else { return }
            loading = nil
            if again { again = false; reload(force: true) }
        }
    }

    private var again = false
    /// Flags being written now.
    private var writing = 0

    /// One room after the other: the call's status tells a missing event (404, no flags) from a
    /// failure (the flags stay as they were).
    private func load() async {
        for roomID in rooms.sorted() {
            guard let content = await fetch(roomID) else { continue }
            contents[roomID] = content
        }
        publish()
    }

    /// The room's content; empty when the event does not exist, nil when the call failed.
    private func fetch(_ roomID: String) async -> [String: Any]? {
        guard let account, let path = Self.path(userID: account.userID, roomID: roomID) else { return nil }
        do {
            let data = try await account.api("GET", path, nil)
            return (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        } catch {
            return MatrixREST.status(of: error) == 404 ? [:] : nil
        }
    }

    /// A room's content as the marks' own request brought it (SessionNews). One that was on its way
    /// while a flag is being written may be the state from before; the write's own answer counts.
    func take(roomID: String, content: [String: Any]) {
        guard writing == 0 else { return }
        contents[roomID] = content
        rooms.insert(roomID)
        publish()
    }

    private func publish() {
        var all = Set<String>()
        for (roomID, content) in contents {
            for root in Self.roots(content) { all.insert(Self.key(roomID, root)) }
        }
        if all != marked { marked = all }
    }

    nonisolated static func path(userID: String, roomID: String) -> String? {
        "/_matrix/client/v3/user/\(MatrixREST.segment(userID))/rooms/\(MatrixREST.segment(roomID))/account_data/\(eventType)"
    }

    // MARK: Writing

    /// Flags or clears one thread: at once on screen, then on the server, built on the server's
    /// newest content (the web may have flagged another thread meanwhile). On failure the old
    /// state comes back; a failed "ungelesen" is said.
    func set(roomID: String, root: String, marked flag: Bool) async {
        guard let hint else { _ = await write(roomID: roomID, root: root, marked: flag); return }
        await hint.action {
            if await write(roomID: roomID, root: root, marked: flag) { hint.markWritten() }
        }
    }

    /// True when the server has it.
    private func write(roomID: String, root: String, marked flag: Bool) async -> Bool {
        let key = Self.key(roomID, root)
        guard marked.contains(key) != flag, let account, let path = Self.path(userID: account.userID, roomID: roomID) else { return false }
        writing += 1
        defer { writing -= 1 }
        rooms.insert(roomID)
        if flag { marked.insert(key) } else { marked.remove(key) }
        let failed = { [weak self] in
            guard let self else { return }
            publish()
            account.notice(flag ? "Das ließ sich gerade nicht als ungelesen markieren."
                                : "Das ließ sich gerade nicht als gelesen markieren.")
        }
        guard let base = await fetch(roomID) else {
            log.error("thread mark: reading the flags failed")
            failed()
            return false
        }
        let content = Self.setting(base, root: root, marked: flag)
        do {
            let body = try JSONSerialization.data(withJSONObject: content)
            _ = try await account.api("PUT", path, body)
            contents[roomID] = content
            publish()
            return true
        } catch {
            log.error("thread mark: writing the flags failed")
            contents[roomID] = base
            failed()
            return false
        }
    }
}
