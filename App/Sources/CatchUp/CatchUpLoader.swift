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
        var post: ChatPost
        /// The post it answers: whose it is, and this one without it.
        var quoted: Quoted?
        struct Quoted: Equatable { let senderID: String, without: ChatPost }
    }

    /// What stands under one name: a post, or pictures sent together with the text before them, by
    /// the room's rule (ios#480).
    struct Row: Identifiable, Equatable {
        let lines: [Line]
        var id: String { lines[0].id }
    }

    static func rows(_ lines: [Line]) -> [Row] {
        let entries = lines.map { line in
            let kind: PictureGroupRule.Entry.Kind = switch line.post.kind {
            case .picture: .picture
            case .text: .text
            case .word: .other
            }
            return PictureGroupRule.Entry(id: line.id, sender: line.senderID, time: line.date, kind: kind, isReply: line.post.isReply)
        }
        var rows: [Row] = [], next = 0
        for group in PictureGroupRule.groups(entries) {
            let ids = Set(group.pictures + (group.text.map { [$0] } ?? []))
            guard let start = lines.firstIndex(where: { ids.contains($0.id) }) else { continue }
            rows += lines[next..<start].map { Row(lines: [$0]) }
            rows.append(Row(lines: Array(lines[start..<start + ids.count])))
            next = start + ids.count
        }
        return rows + lines[next...].map { Row(lines: [$0]) }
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

    /// Nothing of these people: what the card shows from the moment they are blocked until it is
    /// loaded again (ios#609).
    func without(_ blocked: Set<String>) -> CatchUpCard {
        guard !blocked.isEmpty else { return self }
        func rest(_ lines: [Line]) -> [Line] {
            lines.filter { !blocked.contains($0.senderID) }.map { line in
                guard let quoted = line.quoted, blocked.contains(quoted.senderID) else { return line }
                var line = line
                line.post = quoted.without
                line.quoted = nil
                return line
            }
        }
        var card = self
        card.before = rest(before)
        card.new = rest(new)
        return card
    }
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
    /// A card made with another list than now is made again, so a block from another device counts on
    /// every card, one waiting behind the current one too (ios#609).
    private let blocked: @MainActor () -> Set<String>
    private let me: String
    private var cards: [ChatNewsStore.Place: CatchUpCard] = [:]
    /// Who was blocked when each card was made.
    private var madeWithout: [ChatNewsStore.Place: Set<String>] = [:]

    init(api: @escaping API, store: ChatNewsStore, name: @escaping @MainActor (String) async -> String,
         title: @escaping @MainActor (String, String?) -> String?, roomName: @escaping @MainActor (String) -> String,
         blocked: @escaping @MainActor () -> Set<String> = { [] }, me: String = "") {
        self.blocked = blocked
        self.me = me
        self.api = api
        self.store = store
        self.name = name
        self.title = title
        self.roomName = roomName
    }

    func cached(_ group: CatchUpGroup) -> CatchUpCard? { cards[group.id]?.without(blocked()) }

    /// Nil: the server did not answer; the card says so and its buttons still work.
    func card(for group: CatchUpGroup, again: Bool = false) async -> CatchUpCard? {
        if !again, let known = cards[group.id], madeWithout[group.id] == blocked() { return known }
        let room = "/rooms/\(MatrixREST.segment(group.roomID))"
        // Before the requests: the server answers by the list as it is now.
        let hidden = blocked()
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
            if let sender = rootEvent?["sender"] as? String, hidden.contains(sender) { rootEvent = nil }
            var card = await build(group, newestFirst: events.filter { Self.isShown($0) && !hidden.contains($0["sender"] as? String ?? "") },
                                   root: rootEvent, hidden: hidden)
            // Blocked or unblocked while it was made: what was asked for is the answer to another list.
            guard hidden == blocked() else { return await self.card(for: group, again: true) }
            if let fresh = cards[group.id], fresh == card { card = fresh }
            cards[group.id] = card
            madeWithout[group.id] = hidden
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

    private func build(_ group: CatchUpGroup, newestFirst events: [[String: Any]], root: [String: Any]?, hidden: Set<String>) async -> CatchUpCard {
        let selected = Self.select(newestFirst: events, mineOnly: group.mineOnly) { event in
            let post = ChatNews.Post(id: event["event_id"] as? String ?? "", sender: event["sender"] as? String ?? "",
                                     date: Self.date(event), root: group.root)
            return store.isNew(post, roomID: group.roomID) == true
        }
        let known = Dictionary((events + [root].compactMap(\.self)).map { ($0["event_id"] as? String ?? "", $0) }) { first, _ in first }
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
            before: await lines(Array(before.prefix(2).reversed()), of: group, known: known, hidden: hidden),
            new: await lines(shown, of: group, known: known, hidden: hidden),
            more: max(0, total - shown.count),
            mentions: mentions)
    }

    /// Every name on the card is known before it is drawn, so nothing on it moves later.
    private func lines(_ events: [[String: Any]], of group: CatchUpGroup, known: [String: [String: Any]],
                       hidden: Set<String>) async -> [CatchUpCard.Line] {
        // The answered posts that are not here yet, all asked at once.
        let asked = Set(events.compactMap(ChatPost.quotedID)).subtracting(known.keys).map { id in
            (id, Task { try? await api("GET", "/_matrix/client/v3/rooms/\(MatrixREST.segment(group.roomID))/event/\(MatrixREST.segment(id))") })
        }
        var known = known
        for (id, task) in asked {
            known[id] = await task.value.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
        }
        var lines: [CatchUpCard.Line] = []
        for event in events {
            guard var post = await post(event) else { continue }
            var quotedLine: CatchUpCard.Line.Quoted?
            // Without the post it answers when that is gone, or its author is blocked.
            if let quoted = ChatPost.quotedID(event).flatMap({ known[$0] }), !hidden.contains(quoted["sender"] as? String ?? ""),
               let answered = await self.post(quoted) {
                quotedLine = .init(senderID: answered.senderID, without: post)
                post.setQuote(answered, senderName: await name(answered.senderID))
            }
            lines.append(.init(id: post.id, senderID: post.senderID, name: await name(post.senderID), date: post.date, post: post, quoted: quotedLine))
        }
        return lines
    }

    private func post(_ event: [String: Any]) async -> ChatPost? {
        let sender = await name(event["sender"] as? String ?? "")
        guard let post = ChatPost(event: event, senderName: sender, ownUserID: me) else { return nil }
        let unknown = post.mentioned.filter { ChatPosts.names[$0] == nil }
        guard !unknown.isEmpty else { return post }
        for person in unknown { ChatPosts.names[person] = await name(person) }
        // Once more: what VoiceOver reads has the names in it.
        return ChatPost(event: event, senderName: sender, ownUserID: me)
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

    /// A post's content as it reads now, after its last edit.
    nonisolated private static func content(_ event: [String: Any]) -> [String: Any] {
        ChatPost.currentContent(event) ?? event["content"] as? [String: Any] ?? [:]
    }

    /// An article's post in the Blog room by the article's title, not with the link below it.
    nonisolated static func articleTitle(_ event: [String: Any]) -> String? {
        // An edit that leaves the article out does not take it away.
        let article = (content(event)["de.iphoneblog.article"] ?? (event["content"] as? [String: Any])?["de.iphoneblog.article"]) as? [String: Any]
        return (article?["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    /// A thread's title by its first post: one line of plain text, a picture or a file as a word.
    nonisolated static func text(_ event: [String: Any]) -> String {
        let content = content(event)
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
