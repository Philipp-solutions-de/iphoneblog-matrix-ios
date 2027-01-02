//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Conversations of two (hub#234): the room of a request that was accepted. The app
// says which rooms they are. A conversation has no threads: no thread button, menu entry, swipe or
// card, and a reply in a thread, sent from Element, stands among the other messages. The yes to the
// request is a line in the middle with the notice who can read along, not a message of its sender.

import Combine
import Compound
import Foundation
import MatrixRustSDK
import os
import SwiftUI

@MainActor
public final class ChatConversations: ObservableObject {
    public nonisolated struct Conversation: Equatable, Sendable {
        /// The other one, for the title and the composer.
        public let name: String
        /// False: nothing can be sent there any more, and the composer is gone.
        public let isWritable: Bool
        /// The line of the yes, for the one who asked and for the one who accepted.
        public let theirYes: String
        public let myYes: String
        /// The event of the yes, the room's first one; nil until the server has said.
        public let yesID: String?

        public init(name: String, isWritable: Bool, theirYes: String, myYes: String, yesID: String? = nil) {
            self.name = name
            self.isWritable = isWritable
            self.theirYes = theirYes
            self.myYes = myYes
            self.yesID = yesID
        }
    }

    public static let shared = ChatConversations()

    @Published public private(set) var rooms: [String: Conversation] = [:]

    public func set(_ rooms: [String: Conversation]) {
        guard rooms != self.rooms else { return }
        Self.known.withLock {
            $0.rooms = Set(rooms.keys)
            $0.first = rooms.compactMapValues(\.yesID)
        }
        self.rooms = rooms
    }

    /// Signed out: nothing of the last account stays.
    public func reset() {
        set([:])
        Self.known.withLock { $0 = Known() }
    }

    // MARK: Asked off the main actor too, while a timeline is built

    private nonisolated struct Known: Sendable {
        var rooms: Set<String> = []
        /// The events with the yes' field.
        var yes: Set<String> = []
        /// The first of them in each room.
        var first: [String: String] = [:]
    }

    private nonisolated static let known = OSAllocatedUnfairLock(initialState: Known())

    nonisolated static func contains(_ roomID: String) -> Bool { known.withLock { $0.rooms.contains(roomID) } }

    /// Whether this room's timelines have threads.
    nonisolated static func hasThreads(_ roomID: String) -> Bool { !contains(roomID) }

    /// Why a message was deleted is not sent from a conversation: once it is closed the server
    /// refuses a deletion with a reason, and nobody else is there to read one.
    public nonisolated static func deletionReason(_ reason: String?, in roomID: String) -> String? { contains(roomID) ? nil : reason }

    // MARK: The request

    /// The sentence of the request, the reason of its invitation: the conversation's first message.
    /// Other changes of who is there have no line. Rooms with more people leave all of them out
    /// before (JoinedRoomProxy's filter).
    public nonisolated static func sentence(_ change: MembershipChange?, reason: String?) -> String? {
        guard change == .invited, let reason, !reason.isEmpty else { return nil }
        return reason
    }

    // MARK: The yes

    /// The field in the yes' content; nil in a build without direct messages.
    #if DIRECT_MESSAGES
    private nonisolated static let yesField: String? = "de.iphoneblog.dm_accepted"
    #else
    private nonisolated static let yesField: String? = nil
    #endif

    /// Remembers an emote that is a yes. Only its own content says so, never its words.
    nonisolated static func note(_ item: EventTimelineItemProxy) {
        guard let yesField, let eventID = item.id.eventID, !known.withLock({ $0.yes.contains(eventID) }), let json = item.debugInfo.originalJSON, json.contains(yesField),
              isYes(json: json) else { return }
        known.withLock { _ = $0.yes.insert(eventID) }
    }

    public nonisolated static func isYes(json: String) -> Bool {
        guard let yesField else { return false }
        let event = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]
        return ((event?["content"] as? [String: Any])?[yesField] as? NSNumber)?.boolValue == true
    }

    /// Only the first one in the room is the yes; any later one is somebody's own text.
    nonisolated static func isYes(_ eventID: String?, in roomID: String) -> Bool {
        guard let eventID else { return false }
        return known.withLock { $0.yes.contains(eventID) && ($0.first[roomID] ?? eventID) == eventID }
    }
}

/// An emote: in a conversation the yes as a line in the middle, otherwise Element X's row.
struct ChatEmoteRow: View {
    let timelineItem: EmoteRoomTimelineItem
    @EnvironmentObject private var context: TimelineViewModel.Context
    @ObservedObject private var conversations = ChatConversations.shared

    private var style: ChatKitStyle { ChatKitStyle.current }

    private var line: String? {
        guard ChatConversations.isYes(timelineItem.id.eventID, in: context.viewState.roomID), let conversation = conversations.rooms[context.viewState.roomID] else { return nil }
        return timelineItem.isOutgoing ? conversation.myYes : conversation.theirYes
    }

    var body: some View {
        if let line {
            VStack(spacing: 8) {
                Image(systemName: "checkmark.circle")
                    .font(.system(size: 20))
                    .foregroundStyle(style.colors.accent)
                    .accessibilityHidden(true)
                Text(line)
                    .font(style.fonts.time)
                    .foregroundStyle(style.colors.ink3)
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 36)
            .padding(.vertical, 16)
            .accessibilityElement(children: .combine)
            .accessibilityIdentifier("conversation.accepted")
        } else {
            EmoteRoomTimelineView(timelineItem: timelineItem)
        }
    }
}
