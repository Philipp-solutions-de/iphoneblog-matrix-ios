//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Messages imported from Slack into a normal room. The importer writes
// `de.iphoneblog.imported` {source: "slack", channel, ts} into each message's content; the
// event's own time is the Slack time. Such a message shows a small grey "Slack" mark beside its
// author (never for the listed bots) and its Slack channel ("#macos"). Nothing else about the
// room changes: reactions, replies and threads are the room's own.
//
// The SDK's message content drops unknown keys, so the marker is read from the event's JSON once,
// when its timeline item is built, and kept by event ID.

import Foundation
import SwiftUI

nonisolated public enum ChatImported {
    /// What the importer wrote, or nil for a message of the room's own.
    public struct Origin: Equatable, Sendable {
        /// The Slack channel without "#"; empty when the importer named none.
        public let channel: String
    }

    private static let lock = NSLock()
    /// Event ID → origin; `.some(nil)` for a message already read and not imported.
    nonisolated(unsafe) private static var origins: [String: Origin?] = [:]

    /// The origin out of an event's JSON: only `source` "slack" counts.
    public static func origin(json: String?) -> Origin? {
        guard let data = json?.data(using: .utf8),
              let event = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = event["content"] as? [String: Any],
              let imported = content["de.iphoneblog.imported"] as? [String: Any],
              imported["source"] as? String == "slack" else { return nil }
        let channel = (imported["channel"] as? String ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        return Origin(channel: channel)
    }

    /// Whether this event was read already (the JSON is only fetched once per event).
    static func isKnown(_ eventID: String) -> Bool {
        lock.withLock { origins[eventID] != nil }
    }

    static func record(eventID: String, json: String?) {
        let found = origin(json: json)
        lock.withLock { origins[eventID] = .some(found) }
    }

    /// The origin of a message, if it was imported.
    public static func origin(eventID: String?) -> Origin? {
        guard let eventID else { return nil }
        return lock.withLock { origins[eventID] ?? nil }
    }

    /// The "Slack" mark beside the author: imported, and not one of the bots.
    @MainActor public static func marksSender(eventID: String?, senderID: String) -> Bool {
        origin(eventID: eventID) != nil && !ChatKitBots.isBot(senderID)
    }

    /// "#macos" for the row, or nil when the importer named no channel.
    public static func channelLabel(eventID: String?) -> String? {
        guard let channel = origin(eventID: eventID)?.channel, !channel.isEmpty else { return nil }
        return "#" + channel
    }

    /// For tests and sign-out.
    public static func reset() { lock.withLock { origins = [:] } }
}

/// "Slack", small and grey, beside an imported message's author; like the "Bot" pill but neutral.
public struct ChatSlackMark: View {
    public init() {}

    public var body: some View {
        Text("Slack")
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(ChatKitStyle.current.colors.ink2)
            .padding(.horizontal, 6)
            .frame(minHeight: 17)
            .background(ChatKitStyle.current.colors.ink3.opacity(0.18), in: Capsule())
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Slack")
            .accessibilityIdentifier("slack-mark")
    }
}
