//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Accounts their owners deleted ("Konto löschen", option B). The bot lists them in room state
// `de.iphoneblog.deleted` (state key ""); the app reads it and sets `ChatKitDeletedAccounts.ids`.
// Their messages show "Gelöschtes Konto" with the letter avatar, whatever name the old member
// event still carries (`TimelineItemSender` patch). A message the bot erased is redacted with
// the reason "Account wurde gelöscht", which the server accepts from the bot only; it reads
// "Account wurde gelöscht" in its place (`RoomTimelineItemFactory` patch). Thread summaries and
// reply quotes carry no redaction reason: there a redacted message of a listed account reads so.
// The app's own copy of these strings: App/Sources/Matrix/DeletedAccounts.swift.

import Combine
import Foundation
import os

public nonisolated enum ChatKitDeletedAccounts {
    /// The name shown for every deleted account.
    public static let anonName = "Gelöschtes Konto"
    /// The redaction reason of an erased message, and the text shown in its place.
    public static let placeholder = "Account wurde gelöscht"

    private static let storage = OSAllocatedUnfairLock<Set<String>>(initialState: [])

    /// The deleted accounts; the app sets them after sync starts.
    public static var ids: Set<String> {
        get { storage.withLock { $0 } }
        set { storage.withLock { $0 = newValue } }
    }

    public static func isDeleted(_ userID: String) -> Bool {
        storage.withLock { $0.contains(userID) }
    }

    /// True for the bot's redaction of an erased account's message.
    public static func isPlaceholder(reason: String?) -> Bool {
        reason == placeholder
    }

    /// What a redacted message reads where no reason is known (thread summary, reply quote).
    static func redactedText(senderID: String, otherwise: String) -> String {
        isDeleted(senderID) ? placeholder : otherwise
    }
}

/// A thread reply the bot erased: Synapse drops a redacted reply's thread relation, so the bot
/// records it in `de.iphoneblog.deleted` (state key = the thread's root) with its time.
public nonisolated struct ChatErasedReply: Equatable, Sendable {
    public let eventID: String
    public let date: Date

    public init(eventID: String, date: Date) {
        self.eventID = eventID
        self.date = date
    }
}

/// The erased replies of the threads opened, and the rows a thread timeline shows for them:
/// "Account wurde gelöscht" from "Gelöschtes Konto" at each one's time, unless the event is in
/// the timeline anyway. Display only: no menu, reactions or reply (TimelineRowStyler).
/// TimelineController asks on opening a thread and rebuilds its rows when the answer comes.
@MainActor
public final class ChatErasedReplies {
    public static let shared = ChatErasedReplies()

    /// The app's way to read a thread's erased replies.
    public var load: ((_ roomID: String, _ rootEventID: String) async -> [ChatErasedReply])?
    /// The key (`roomID|rootEventID`) of a thread whose erased replies just arrived.
    let changes = PassthroughSubject<String, Never>()

    /// The unique IDs of these rows start so.
    nonisolated static let prefix = "iphoneblog-erased-"

    private var replies: [String: [ChatErasedReply]] = [:]
    private var loading: Set<String> = []

    nonisolated static func key(_ roomID: String, _ rootEventID: String) -> String { roomID + "|" + rootEventID }

    /// Signed out: nothing of the last account stays.
    public func reset() {
        replies = [:]
        loading = []
    }

    /// Reads the thread's erased replies once per opening; `changes` says when they are in.
    func request(roomID: String, rootEventID: String) {
        let key = Self.key(roomID, rootEventID)
        guard let load, loading.insert(key).inserted else { return }
        Task { [weak self] in
            let found = await load(roomID, rootEventID)
            guard let self else { return }
            self.loading.remove(key)
            guard self.replies[key] != found else { return }
            self.replies[key] = found
            self.changes.send(key)
        }
    }

    /// The thread's items with a row for each erased reply that is not shown, right after the
    /// last message at or before its time. One older than the oldest message loaded waits for
    /// its page. Rows from an earlier call are replaced.
    func insert(into items: inout [RoomTimelineItemProtocol], roomID: String, rootEventID: String) {
        items.removeAll { $0.id.uniqueID.value.hasPrefix(Self.prefix) }
        guard let stones = replies[Self.key(roomID, rootEventID)], !stones.isEmpty else { return }
        let events: [(index: Int, date: Date, eventID: String?)] = items.enumerated().compactMap { index, item in
            guard let event = item as? EventBasedTimelineItemProtocol else { return nil }
            return (index, event.timestamp, event.id.eventID)
        }
        guard let oldest = events.first?.date, let lastIndex = events.last?.index else { return }
        let shown = Set(events.compactMap(\.eventID))
        var inserts: [(at: Int, order: Int, item: RoomTimelineItemProtocol)] = []
        for (order, stone) in stones.sorted(by: { $0.date < $1.date }).enumerated()
        where !shown.contains(stone.eventID) && stone.date >= oldest {
            let at = events.first { $0.date > stone.date }?.index ?? lastIndex + 1
            inserts.append((at, order, Self.row(stone)))
        }
        // From the end, so earlier indexes stay valid; same place: the later one first.
        for insert in inserts.sorted(by: { ($0.at, $0.order) > ($1.at, $1.order) }) {
            items.insert(insert.item, at: insert.at)
        }
    }

    private static func row(_ stone: ChatErasedReply) -> RoomTimelineItemProtocol {
        var properties = RoomTimelineItemProperties()
        properties.isThreaded = true
        return RedactedRoomTimelineItem(id: .event(uniqueID: .init(prefix + stone.eventID), eventOrTransactionID: .eventID(stone.eventID)),
                                        body: ChatKitDeletedAccounts.placeholder,
                                        timestamp: stone.date,
                                        isOutgoing: false,
                                        isEditable: false,
                                        canBeRepliedTo: false,
                                        sender: TimelineItemSender(id: "", displayName: ChatKitDeletedAccounts.anonName),
                                        properties: properties)
    }
}
