//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Which messages of a channel have a thread, and how many replies (hub#198). The SDK removes the
// server's note about a message's thread before it stores the message, so after the app's next
// start most messages come back from the device without it and had no thread card (since
// matrix-rust-sdk #7034; a fix is open there, #7198). This list comes from the server's thread API
// (`GET /rooms/{room}/threads`), a page of 100 threads per request, and is kept on the device. A
// message whose thread the SDK reports keeps the SDK's card.
//
// No request per message and none before the channel shows its messages: the rows say how far back
// they reach (`needs`), and the pages follow as far as that, newest activity first.

import Combine
import Foundation
import MatrixRustSDK
import UIKit

@MainActor
final class ChatThreadRoots: ObservableObject {
    static let shared = ChatThreadRoots(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("thread-lists", isDirectory: true))

    /// One thread, as the server last counted it.
    nonisolated struct Thread: Codable, Equatable, Sendable {
        var count: Int
        /// Its newest reply's time.
        var last: Date
        /// Up to three people who wrote in it, the newest first; from the list only the last one.
        var repliers: [String]
        /// The count `repliers` was read whole for, from the thread's own replies; nil: never.
        var wholeAt: Int?
        /// More than the newest one may have written in it, and nobody asked who.
        var lacksRepliers: Bool { count > 1 && wholeAt != count }
        /// The full reading of the list (`List.pass`) that last had it.
        var pass = 0
    }

    /// One page of the server's list.
    nonisolated struct Page: Equatable, Sendable {
        /// By root. One whose first message was deleted is still in it: the replies are others'.
        var threads: [String: Thread]
        /// Every thread that has news newer than this is on this page or an earlier one. Nil: the
        /// page is empty.
        var reaches: Date?
        /// The next page's token; nil at the end.
        var next: String?
        var newest: Date? { threads.values.map(\.last).max() }
    }

    /// What is known of one room's threads.
    nonisolated struct List: Codable, Equatable, Sendable {
        var threads: [String: Thread] = [:]
        /// Every thread with news since this time is in `threads`; a thread's news is never older
        /// than its first message, so every message since then is covered.
        var covered = Date.distantFuture
        /// Where the list goes on below `covered`.
        var next: String?
        var pass = 0
        /// The last time the list was read from its top, and from its top anew (older threads again).
        var refreshed: Date?
        var renewed: Date?
        /// Who was blocked then: the server leaves their threads and replies out (ios#609).
        var without: Set<String>?
        /// The newest reply the list named then: the news are read down to it. Not the newest in
        /// `threads`, which one thread's own request can move past news of others (`note`).
        var top: Date?

        /// A page read from the server. A thread the server should have named by now but did not
        /// (its replies are deleted) goes. `known`: the threads the pages
        /// before it named, when only the news were read.
        mutating func take(_ page: Page, known: Set<String>? = nil) {
            for (root, thread) in page.threads {
                var thread = thread
                thread.pass = pass
                // The list names only the newest replier; who wrote before is still right.
                if let old = threads[root] {
                    let others = old.repliers.filter { !thread.repliers.contains($0) }
                    thread.repliers = Array((thread.repliers + others).prefix(3))
                    thread.wholeAt = old.wholeAt
                }
                threads[root] = thread
            }
            let bound = page.next == nil ? Date.distantPast : page.reaches ?? .distantFuture
            threads = threads.filter { root, thread in
                if page.threads[root] != nil || thread.last <= bound { return true }
                return known?.contains(root) ?? (thread.pass == pass)
            }
        }
    }

    /// A list read less than this long ago is not read again when the channel opens.
    static let freshFor: TimeInterval = 5 * 60
    /// The older pages are read again after this long: a count there changes when a reply is deleted.
    static let renewAfter: TimeInterval = 24 * 3600
    /// The most pages of one room per app start: its 2000 threads with the newest replies.
    static let pageLimit = 20

    private let folder: URL
    /// Before the first request, so the channel's own loading goes first; after a failed one.
    private let delay: Duration
    private let retry: Duration
    private let now: () -> Date
    /// Reads one page (room, token); nil when the server did not answer.
    private var fetch: ((String, String?) async -> Page?)?
    private var userID = ""
    private var lists: [String: List] = [:]
    /// The oldest message a room has shown since the app started.
    private var needed: [String: Date] = [:]
    private var running = Set<String>()
    private var pages: [String: Int] = [:]
    private var lastRoom: String?
    private var foreground: AnyCancellable?
    private var blockedWatch: AnyCancellable?
    /// Who is blocked; nil while the app has not said it.
    var blocked: () -> Set<String>? = { ChatKitBlocked.shared.isKnown ? ChatKitBlocked.shared.ids : nil }
    private var showing: Task<Void, Never>?
    private let disk = DispatchQueue(label: "thread-lists", qos: .utility)

    init(folder: URL, delay: Duration = .seconds(1), retry: Duration = .seconds(15), now: @escaping () -> Date = { .now }) {
        self.folder = folder
        self.delay = delay
        self.retry = retry
        self.now = now
        // Replies to older threads may have come meanwhile; the rows on screen do not appear again.
        foreground = NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in
                Task { @MainActor in
                    guard let self, let room = self.lastRoom else { return }
                    self.start(room)
                }
            }
        // Blocked or unblocked, here or on another device: the room on screen at once, others when they open.
        blockedWatch = ChatKitBlocked.shared.$ids.dropFirst().removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                guard let self, let room = lastRoom else { return }
                start(room)
            }
    }

    /// The account's chat starts.
    func attach(userID: String, fetch: @escaping (String, String?) async -> Page?) {
        if self.userID != userID { lists = [:]; needed = [:]; pages = [:]; lastRoom = nil }
        self.userID = userID
        self.fetch = fetch
    }

    /// Signed out: no list of the account stays, in memory or on the device (ios#378).
    func forget() {
        fetch = nil
        userID = ""
        lists = [:]
        needed = [:]
        pages = [:]
        lastRoom = nil
        disk.async { [folder] in try? FileManager.default.removeItem(at: folder) }
    }

    /// The thread under this message, as the server last counted it.
    func thread(roomID: String, rootEventID: String) -> Thread? { list(roomID).threads[rootEventID] }

    /// A message of the channel is on screen, written at this time.
    func needs(roomID: String, since date: Date) {
        lastRoom = roomID
        if date < needed[roomID] ?? .distantFuture { needed[roomID] = date }
        start(roomID)
    }

    /// A thread's replies were read for its card or its screen: the newest count, and who wrote.
    /// The row that asked shows them already, so nobody is told.
    func note(roomID: String, rootEventID: String, count: Int, last: Date?, repliers: [String]) {
        var list = list(roomID)
        guard count > 0 else {
            guard list.threads.removeValue(forKey: rootEventID) != nil else { return }
            return keep(list, roomID)
        }
        guard let last = last ?? list.threads[rootEventID]?.last else { return }
        let thread = Thread(count: count, last: last, repliers: repliers, wholeAt: count, pass: list.pass)
        guard list.threads[rootEventID] != thread else { return }
        list.threads[rootEventID] = thread
        keep(list, roomID)
    }

    // MARK: Reading

    private func wants(_ roomID: String) -> Bool {
        guard fetch != nil, let needed = needed[roomID] else { return false }
        let list = list(roomID)
        if isStale(list) { return true }
        return list.next != nil && list.covered > needed && pages[roomID] ?? 0 < Self.pageLimit
    }

    private func isStale(_ list: List) -> Bool {
        list.refreshed.map { now().timeIntervalSince($0) >= Self.freshFor } ?? true || isFromBeforeBlock(list)
    }

    /// Read while others were blocked than now.
    private func isFromBeforeBlock(_ list: List) -> Bool {
        guard let blocked = blocked(), list.refreshed != nil else { return false }
        return blocked != list.without ?? []
    }

    private func start(_ roomID: String) {
        guard !running.contains(roomID), wants(roomID) else { return }
        running.insert(roomID)
        Task {
            try? await Task.sleep(for: delay)
            #if DEBUG
            await Self.heldBack()
            #endif
            var failures = 0
            while wants(roomID), failures < 3 {
                if await read(roomID) { failures = 0 } else {
                    failures += 1
                    try? await Task.sleep(for: retry)
                }
            }
            running.remove(roomID)
        }
    }

    /// Reads the news from the list's top, or the next older page. False: the server did not answer.
    private func read(_ roomID: String) async -> Bool {
        guard isStale(list(roomID)) else { return await page(roomID, from: list(roomID).next) { list, page in
            list.take(page)
            list.covered = page.next == nil ? .distantPast : min(list.covered, page.reaches ?? list.covered)
            list.next = page.next
        } != nil }

        let old = list(roomID)
        let renew = old.renewed.map { now().timeIntervalSince($0) >= Self.renewAfter } ?? true
        guard !renew, !isFromBeforeBlock(old), let newest = old.top else {
            let without = blocked()
            return await page(roomID, from: nil) { [now] list, page in
                list.pass += 1
                list.take(page)
                list.covered = page.next == nil ? .distantPast : page.reaches ?? .distantFuture
                list.next = page.next
                list.refreshed = now()
                list.renewed = now()
                list.without = without
                list.top = page.newest
            } != nil
        }
        // Only the news: from the top down to the newest reply known before.
        var from: String?
        var top: Date?
        var known = Set<String>()
        for number in 1...Self.pageLimit {
            guard let page = await page(roomID, from: from, change: { [now, known, top] list, page in
                list.take(page, known: known)
                let met = page.next == nil || (page.reaches.map { $0 <= newest } ?? true)
                if met || number == Self.pageLimit {
                    list.refreshed = now()
                    list.top = top ?? page.newest ?? newest
                }
                if !met, number == Self.pageLimit { list.covered = page.reaches ?? .distantFuture; list.next = page.next }
            }) else { return false }
            guard let next = page.next, let reaches = page.reaches, reaches > newest else { break }
            known.formUnion(page.threads.keys)
            top = top ?? page.newest
            from = next
        }
        return true
    }

    private func page(_ roomID: String, from: String?, change: (inout List, Page) -> Void) async -> Page? {
        let user = userID
        guard let page = await fetch?(roomID, from), userID == user else { return nil }
        pages[roomID, default: 0] += 1
        var list = list(roomID)
        let before = list.threads
        change(&list, page)
        keep(list, roomID)
        if before != list.threads { show() }
        return page
    }

    /// The rows draw their new cards. Not under a scrolling finger: only a list that rests holds the
    /// message the reader looks at (ChatPlace).
    private func show() {
        guard showing == nil else { return }
        showing = Task {
            for _ in 0..<50 where ChatJump.isScrolling { try? await Task.sleep(for: .milliseconds(100)) }
            showing = nil
            objectWillChange.send()
        }
    }

    // MARK: On the device

    private func file(_ roomID: String) -> URL {
        folder.appendingPathComponent(MatrixREST.segment(userID), isDirectory: true)
            .appendingPathComponent(MatrixREST.segment(roomID) + ".json")
    }

    private func list(_ roomID: String) -> List {
        if let list = lists[roomID] { return list }
        guard !userID.isEmpty else { return List() }
        let list = (try? Data(contentsOf: file(roomID))).flatMap { try? JSONDecoder().decode(List.self, from: $0) } ?? List()
        lists[roomID] = list
        return list
    }

    private func keep(_ list: List, _ roomID: String) {
        guard !userID.isEmpty else { return }
        lists[roomID] = list
        let file = file(roomID)
        disk.async {
            guard let data = try? JSONEncoder().encode(list) else { return }
            try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            try? data.write(to: file, options: .atomic)
        }
    }

    /// Waits until everything is on the device, for the tests.
    func flush() { disk.sync {} }
}

// MARK: - The server's answer

nonisolated extension ChatThreadRoots.Page {
    /// `GET /_matrix/client/v1/rooms/{room}/threads` (Matrix 1.4): each thread's first message with
    /// its count and newest reply; the threads with the newest replies first. About 1 KB per
    /// thread, a sixth of that compressed.
    static func path(roomID: String, from: String?) -> String {
        "/_matrix/client/v1/rooms/\(MatrixREST.segment(roomID))/threads?limit=100" + (from.map { "&from=\(MatrixREST.segment($0))" } ?? "")
    }

    init?(_ data: Data) {
        guard let answer = try? JSONDecoder().decode(Answer.self, from: data) else { return nil }
        var threads: [String: ChatThreadRoots.Thread] = [:]
        var times: [Date] = []
        for event in answer.chunk {
            guard let bundled = event.unsigned?.relations?.thread, let time = bundled.latest?.time ?? event.time else { continue }
            let last = Date(timeIntervalSince1970: time / 1000)
            times.append(last)
            guard bundled.count > 0 else { continue }
            // The list names only the newest replier: a card shows one face until its own
            // replies are read (ChatThreadActivity, asked again until they come, ios#608).
            threads[event.id] = .init(count: bundled.count, last: last, repliers: [bundled.latest?.sender].compactMap(\.self))
        }
        // Not the last one's time alone: one reply with a wrong date would claim too much.
        self.init(threads: threads, reaches: times.suffix(3).max(), next: answer.next)
    }

    private struct Answer: Decodable {
        struct Event: Decodable {
            struct Latest: Decodable {
                let sender: String?
                let time: Double?
                enum CodingKeys: String, CodingKey { case sender, time = "origin_server_ts" }
            }
            struct Bundled: Decodable {
                let count: Int
                let latest: Latest?
                enum CodingKeys: String, CodingKey { case count, latest = "latest_event" }
            }
            struct Relations: Decodable {
                let thread: Bundled?
                enum CodingKeys: String, CodingKey { case thread = "m.thread" }
            }
            struct Unsigned: Decodable {
                let relations: Relations?
                enum CodingKeys: String, CodingKey { case relations = "m.relations" }
            }
            let id: String
            let time: Double?
            let unsigned: Unsigned?
            enum CodingKeys: String, CodingKey { case id = "event_id", time = "origin_server_ts", unsigned }
        }
        let chunk: [Event]
        let next: String?
        enum CodingKeys: String, CodingKey { case chunk, next = "next_batch" }
    }
}

extension ChatThreadRoots {
    #if DEBUG
    /// UI tests: the file whose appearance lets the list come (TestSignal). Until then no list is read.
    private static let releasedBy = ProcessInfo.processInfo.environment["IPHONEBLOG_THREAD_LIST_LATE"]
    /// UI tests: no card before the list is there, whatever the SDK knows (TimelineRowStyler).
    static let comesLate = releasedBy != nil

    /// Waits for the test, not for a time: how long it needs until it has looked differs from run to run.
    private static func heldBack() async {
        guard let releasedBy else { return }
        while !FileManager.default.fileExists(atPath: releasedBy) { try? await Task.sleep(for: .milliseconds(100)) }
    }
    #endif

    /// Reads the lists with the account's client.
    func attach(client: Client, userID: String) {
        #if DEBUG
        // UI tests: no list from the last start, and the new one comes when the test says so.
        if Self.comesLate {
            forget()
            flush()
        }
        #endif
        attach(userID: userID) { roomID, from in
            await Page.load(client: client, roomID: roomID, from: from)
        }
    }
}

extension ChatThreadRoots.Page {
    /// Nil when the server did not answer.
    static func load(client: Client, roomID: String, from: String?) async -> Self? {
        guard let session = try? client.session(),
              let request = MatrixREST.request(homeserver: client.homeserver(), path: path(roomID: roomID, from: from),
                                               token: session.accessToken, timeout: 30),
              let answer = try? await MatrixREST.send(request), answer.ok else { return nil }
        return Self(answer.data)
    }
}
