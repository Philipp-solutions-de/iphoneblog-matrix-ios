//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Who is active, on the chat server (hub#237): Matrix's own presence, and one word of ours. The rules,
// who has a dot and who sees one, are the server's (infra `docs/presence.md`).

import Foundation

@MainActor
struct ActivePeopleServer {
    typealias Call = @MainActor (_ method: String, _ path: String, _ body: Data?) async throws -> (Data, Int)

    /// The account's own switch, account data: `{"show": false}`. Missing: on.
    nonisolated static let setting = "de.iphoneblog.presence"
    /// What the server says of one's own presence where this account has the dot. Without the dot
    /// Synapse answers "offline" to everybody, which looks like a yes.
    nonisolated static let mark = "de.iphoneblog.presence"

    let userID: String
    let call: Call

    enum Switch: Equatable { case on, off, noAnswer }

    /// Whether this account has the green dot. Only the server's own word is a yes.
    func isOn() async -> Switch {
        guard let (json, status) = try? await send("GET", ownStatus) else { return .noAnswer }
        switch status {
        case 200: return json["status_msg"] as? String == Self.mark ? .on : .off
        case 401, 429, 500...: return .noAnswer
        default: return .off
        }
    }

    enum Look: Equatable {
        /// Who changed since the last answer, and where the next one goes on.
        case answer([String: Bool], next: String)
        /// The place it went on from is not known there any more.
        case startAgain
        case noAnswer
    }

    /// One short sync that carries nothing but presence, and says that this account is active.
    func look(since: String?, isActive: Bool) async -> Look {
        guard let (json, status) = try? await send("GET", Self.path(since: since, isActive: isActive)) else { return .noAnswer }
        guard status == 200, let next = json["next_batch"] as? String else {
            return since != nil && [400, 403, 404].contains(status) ? .startAgain : .noAnswer
        }
        let events = (json["presence"] as? [String: Any])?["events"] as? [[String: Any]] ?? []
        return .answer(events.reduce(into: [:]) { people, event in
            guard let sender = event["sender"] as? String else { return }
            people[sender] = (event["content"] as? [String: Any])?["presence"] as? String == "online"
        }, next: next)
    }

    static func path(since: String?, isActive: Bool) -> String {
        let none = ["types": [String]()]
        let filter: [String: Any] = ["room": ["rooms": [String]()], "account_data": none, "presence": ["types": ["m.presence"]]]
        let data = (try? JSONSerialization.data(withJSONObject: filter, options: .sortedKeys)) ?? Data("{}".utf8)
        return "/_matrix/client/v3/sync?timeout=0&set_presence=\(isActive ? "online" : "offline")"
            + "&filter=" + MatrixREST.segment(String(decoding: data, as: UTF8.self))
            + (since.map { "&since=" + MatrixREST.segment($0) } ?? "")
    }

    /// This device is no longer active. Others of the same account keep the dot.
    func leave() async { _ = try? await send("PUT", ownStatus, ["presence": "offline"]) }

    /// Nil without an answer.
    func shows() async -> Bool? {
        guard let (json, status) = try? await send("GET", ownSetting) else { return nil }
        if status == 404 { return true }
        // As the server reads it: anything but a plain yes is off.
        return status == 200 ? json["show"].map { $0 as? Bool == true } ?? true : nil
    }

    func setShows(_ on: Bool) async -> Bool {
        (try? await send("PUT", ownSetting, ["show": on]))?.1 == 200
    }

    private var ownStatus: String { "/_matrix/client/v3/presence/\(MatrixREST.segment(userID))/status" }
    private var ownSetting: String { "/_matrix/client/v3/user/\(MatrixREST.segment(userID))/account_data/\(Self.setting)" }

    private func send(_ method: String, _ path: String, _ body: [String: Any]? = nil) async throws -> ([String: Any], Int) {
        let (data, status) = try await call(method, path, body.map { try JSONSerialization.data(withJSONObject: $0) })
        return ((try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:], status)
    }
}
