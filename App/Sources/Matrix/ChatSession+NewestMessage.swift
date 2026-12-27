//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A conversation's newest message (hub#205): what a row of "Für dich" reads up to when the server
// counts more than the list holds. The red dots' store first; where it has nothing of the room,
// one request.

import Foundation
import IBChatKit

extension ChatSession {
    /// The newest message of a room's own timeline (`root` nil) or of a thread; nil when there is
    /// none or the server did not answer.
    func newestMessage(roomID: String, root: String?) async -> (eventID: String, date: Date)? {
        if let room = ChatNewsStore.shared.rooms[roomID] {
            let known = root.map { root in room.threads.first { $0.root == root }?.replies.last } ?? room.posts.last
            if let known { return (known.id, known.date) }
        }
        let room = MatrixREST.segment(roomID)
        if let root {
            let path = "/_matrix/client/v1/rooms/\(room)/relations/\(MatrixREST.segment(root))/m.thread?dir=b&limit=1"
            return await messagePage(path)?.events.lazy.compactMap(Self.message).first
        }
        // A busy thread can fill a whole page with its replies: on to older ones, up to a limit.
        let filter = #"{"types":["m.room.message"]}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        var from: String?
        for _ in 0..<Self.newestMessagePages {
            var path = "/_matrix/client/v3/rooms/\(room)/messages?dir=b&limit=100&filter=\(filter)"
            if let token = from?.addingPercentEncoding(withAllowedCharacters: .alphanumerics) { path += "&from=\(token)" }
            guard let page = await messagePage(path) else { return nil }
            if let newest = Self.newestOwn(page.events) { return newest }
            guard let end = page.end, end != from else { return nil }
            from = end
        }
        return nil
    }

    /// The newest message of a conversation of two. A reply in a thread, sent from Element, is one of
    /// its messages (hub#234).
    func newestInConversation(_ roomID: String) async -> (eventID: String, date: Date)? {
        if let room = ChatNewsStore.shared.rooms[roomID],
           let known = (room.posts + room.threads.flatMap(\.replies)).max(by: { $0.date < $1.date }) { return (known.id, known.date) }
        let filter = #"{"types":["m.room.message"]}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
        return await messagePage("/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/messages?dir=b&limit=1&filter=\(filter)")?.events.lazy.compactMap(Self.message).first
    }

    private nonisolated static let newestMessagePages = 10

    private func messagePage(_ path: String) async -> (events: [[String: Any]], end: String?)? {
        guard let data = try? await api("GET", path),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let events = json["chunk"] as? [[String: Any]] else { return nil }
        return (events, json["end"] as? String)
    }

    /// The newest message of the room's own timeline, `events` newest first. Not a thread's reply,
    /// and neither an edit nor a deleted message: they do not say whether they belong to a thread.
    nonisolated static func newestOwn(_ events: [[String: Any]]) -> (eventID: String, date: Date)? {
        events.lazy.filter { event in
            let relation = (event["content"] as? [String: Any])?["m.relates_to"] as? [String: Any]
            let kind = relation?["rel_type"] as? String
            return kind != "m.thread" && kind != "m.replace" && (event["unsigned"] as? [String: Any])?["redacted_because"] == nil
        }.compactMap(message).first
    }

    private nonisolated static func message(_ event: [String: Any]) -> (eventID: String, date: Date)? {
        guard let id = event["event_id"] as? String, let ts = event["origin_server_ts"] as? NSNumber else { return nil }
        return (id, Date(timeIntervalSince1970: ts.doubleValue / 1000))
    }
}
