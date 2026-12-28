//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **What a card shows** (hub#202): a group's new posts, fetched from the server and drawn by the
// stack itself, not by a timeline, so nothing on a card sends a receipt (C33). Which posts are new
// the store says (ChatNewsStore.isNew): the same rule as the dots.

import Foundation
import IBChatKit

struct CatchUpCard: Equatable {
    struct Line: Identifiable, Equatable {
        let id: String
        let senderID: String
        var name: String
        let date: Date
        let text: String
    }

    var title: String
    /// The room a thread is in; nil for a room's own card.
    var roomName: String?
    /// Up to two posts before the first new one, greyed, so the new ones have their context.
    var before: [Line]
    var new: [Line]
    /// New posts older than those on the card: "und 23 weitere". "Gelesen" reads them too, so
    /// the card says so.
    var more: Int
    /// The newest post the card knew when it was drawn: "Gelesen" reads up to it and not to one
    /// that arrived since.
    var newest: Line? { new.last }
    /// A mention of me among the new ones: its count, as the pill on the dots.
    var mentions: Int?
}

@MainActor
final class CatchUpLoader {
    /// The most new posts a card shows; a longer thread opens in full (hub#202).
    static let shown = 15

    typealias API = @MainActor (_ method: String, _ path: String) async throws -> Data
    private let api: API
    private let store: ChatNewsStore
    private let name: @MainActor (String) async -> String
    private let title: @MainActor (_ roomID: String, _ root: String?) -> String?
    private let roomName: @MainActor (String) -> String
    /// The people this account blocked: their posts are not on a card, as in the timelines.
    private let blocked: @MainActor () async -> Set<String>
    private var blockedNow: Set<String>?
    private var cards: [ChatNewsStore.Place: CatchUpCard] = [:]

    init(api: @escaping API, store: ChatNewsStore, name: @escaping @MainActor (String) async -> String,
         title: @escaping @MainActor (String, String?) -> String?, roomName: @escaping @MainActor (String) -> String,
         blocked: @escaping @MainActor () async -> Set<String> = { [] }) {
        self.blocked = blocked
        self.api = api
        self.store = store
        self.name = name
        self.title = title
        self.roomName = roomName
    }

    func cached(_ group: CatchUpGroup) -> CatchUpCard? { cards[group.id] }

    /// Nil: the server did not answer; the card says so and its buttons still work.
    func card(for group: CatchUpGroup, again: Bool = false) async -> CatchUpCard? {
        if !again, let known = cards[group.id] { return known }
        let room = "/rooms/\(MatrixREST.segment(group.roomID))"
        do {
            var events: [[String: Any]]
            var rootEvent: [String: Any]?
            if let root = group.root {
                let path = "/_matrix/client/v1\(room)/relations/\(MatrixREST.segment(root))/m.thread?dir=b&limit=40"
                events = Self.chunk(try await api("GET", path))
                rootEvent = try? JSONSerialization.jsonObject(with: try await api("GET", "/_matrix/client/v3\(room)/event/\(MatrixREST.segment(root))")) as? [String: Any]
            } else {
                let filter = MatrixREST.segment(#"{"types":["m.room.message"]}"#)
                events = Self.chunk(try await api("GET", "/_matrix/client/v3\(room)/messages?dir=b&limit=40&filter=\(filter)"))
                    .filter { PushText.threadRoot(ofContent: $0["content"] as? [String: Any] ?? [:]) == nil }
            }
            if blockedNow == nil { blockedNow = await blocked() }
            let hidden = blockedNow ?? []
            if let sender = rootEvent?["sender"] as? String, hidden.contains(sender) { rootEvent = nil }
            var card = await build(group, newestFirst: events.filter { Self.isShown($0) && !hidden.contains($0["sender"] as? String ?? "") },
                                   root: rootEvent)
            if let fresh = cards[group.id], fresh == card { card = fresh }
            cards[group.id] = card
            return card
        } catch {
            return nil
        }
    }

    /// The card's posts, newest first: the new ones and up to two before them. A place on Stumm
    /// (`mineOnly`) shows only the new posts that mean me, without the rest around them.
    static func select(newestFirst events: [[String: Any]], mineOnly: Set<String>?,
                       isNew: ([String: Any]) -> Bool) -> (new: [[String: Any]], before: [[String: Any]]) {
        if let mineOnly {
            return (events.filter { mineOnly.contains($0["event_id"] as? String ?? "") }, [])
        }
        var new: [[String: Any]] = [], before: [[String: Any]] = []
        for event in events {
            if before.isEmpty, isNew(event) {
                new.append(event)
            } else if !new.isEmpty || before.count < 2 {
                before.append(event)
                if before.count == 2 { break }
            }
        }
        return (new, before)
    }

    private func build(_ group: CatchUpGroup, newestFirst events: [[String: Any]], root: [String: Any]?) async -> CatchUpCard {
        let selected = Self.select(newestFirst: events, mineOnly: group.mineOnly) { event in
            let post = ChatNews.Post(id: event["event_id"] as? String ?? "", sender: event["sender"] as? String ?? "",
                                     date: Self.date(event), root: group.root)
            return store.isNew(post, roomID: group.roomID) == true
        }
        let new = selected.new
        var before = selected.before
        // A thread's start post is its first context when nothing of it was read; a thread
        // without a name has it as its title already. Not on Stumm: only what means me shows.
        let name = title(group.roomID, group.root)
        if group.mineOnly == nil, let root, name != nil, before.count < 2, new.count < 40 { before.append(root) }
        let total = group.mineOnly?.count ?? store.newCount(roomID: group.roomID, root: group.root) ?? new.count
        let shown = Array(new.prefix(Self.shown).reversed())
        let mark = group.root.map { store.mark(roomID: group.roomID, root: $0) } ?? store.mark(roomID: group.roomID)
        var mentions: Int?
        if case .mentions(let count, _)? = mark { mentions = count }
        return CatchUpCard(
            title: name ?? root.map { Self.articleTitle($0) ?? Self.text($0) } ?? roomName(group.roomID),
            roomName: group.root == nil ? nil : roomName(group.roomID),
            before: await lines(Array(before.prefix(2).reversed())),
            new: await lines(shown),
            more: max(0, total - shown.count),
            mentions: mentions)
    }

    private func lines(_ events: [[String: Any]]) async -> [CatchUpCard.Line] {
        var lines: [CatchUpCard.Line] = []
        for event in events {
            let sender = event["sender"] as? String ?? ""
            lines.append(.init(id: event["event_id"] as? String ?? UUID().uuidString, senderID: sender, name: await name(sender),
                               date: Self.date(event), text: Self.text(event)))
        }
        return lines
    }

    // MARK: Events

    nonisolated static func chunk(_ data: Data) -> [[String: Any]] {
        ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any])?["chunk"] as? [[String: Any]] ?? []
    }

    /// A message with something to show: no edit, nothing deleted.
    nonisolated static func isShown(_ event: [String: Any]) -> Bool {
        guard event["type"] as? String == "m.room.message", let content = event["content"] as? [String: Any], !content.isEmpty else { return false }
        let relation = content["m.relates_to"] as? [String: Any]
        return relation?["rel_type"] as? String != "m.replace"
    }

    nonisolated static func date(_ event: [String: Any]) -> Date {
        Date(timeIntervalSince1970: (event["origin_server_ts"] as? Double ?? 0) / 1000)
    }

    /// An article's post in the Blog room by the article's title, not with the link below it.
    nonisolated static func articleTitle(_ event: [String: Any]) -> String? {
        let article = (event["content"] as? [String: Any])?["de.iphoneblog.article"] as? [String: Any]
        return (article?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// Text as text; a picture, a video, a file only as a word, so the card shows no media the
    /// room would not (hub#202).
    nonisolated static func text(_ event: [String: Any]) -> String {
        let content = event["content"] as? [String: Any] ?? [:]
        switch content["msgtype"] as? String {
        case "m.image": return "Foto"
        case "m.video": return "Video"
        case "m.audio": return "Audio"
        case "m.file": return "Datei"
        case "m.location": return "Standort"
        default: return PushText.withoutReplyFallback(PushText.body(ofContent: content))
        }
    }
}
