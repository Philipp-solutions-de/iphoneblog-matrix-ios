//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A message the server refused says so (ios#530). Element X draws its failure mark, and the way to
// its choice "Erneut versuchen / Nachricht entfernen", inside the bubble our rows do not have: a
// refused message looked sent. The row draws this mark under the message instead; the tap opens
// Element X's own alert (`itemSendInfoTapped`), and retrying and removing are the SDK's.
//
// A message the network kept back is no failure: it is `.sending` until it goes out (ios#606,
// one patch in TimelineItemProxy.swift), and shows the circle, not this mark.

import Compound
import SwiftUI

enum ChatSendFailure {
    /// The server said no, and the message stays unsent until its writer decides.
    static func isRefused(_ status: TimelineItemDeliveryStatus?) -> Bool {
        guard case .sendingFailed = status else { return false }
        return true
    }

    /// How many of these messages are in the conversation. One the server refused is only on this
    /// device; one with an event ID is on the server, and only an edit or a reaction was refused.
    static func count(_ rows: [RoomTimelineItemType]) -> Int {
        rows.count { row in row.id.eventID != nil || !isRefused(row.message?.properties.deliveryStatus) }
    }

    /// What the choice says about the reason. The original, English and with the server's codes,
    /// goes to the log only.
    static func explain(_ reason: String?) -> String {
        MXLog.error("A message was refused: \(reason ?? "no reason given")")
        return words(for: reason)
    }

    static func words(for reason: String?) -> String {
        let reason = reason?.lowercased() ?? ""
        func says(_ signs: String...) -> Bool { signs.contains(where: reason.contains) }
        if says("m_too_large", "[413", "413 payload", "413 request entity") { return "Die Nachricht ist zu groß." }
        if says("m_limit_exceeded", "[429") { return "Das waren zu viele Nachrichten in kurzer Zeit. Versuch es gleich noch einmal." }
        // M_FORBIDDEN alone has many reasons; these are Synapse's words for this one (event_auth.py).
        if says("permission to post", "not in room") { return "Du darfst in diesem Raum nicht schreiben." }
        if says("missingmediacontent") { return "Die Datei ist auf diesem Gerät nicht mehr da. Wähl sie bitte neu aus." }
        return "Der Server hat die Nachricht nicht angenommen."
    }
}

extension RoomTimelineItemType {
    /// The kinds a member can send.
    var message: EventBasedTimelineItemProtocol? {
        switch self {
        case .text(let item): item
        case .image(let item): item
        case .video(let item): item
        case .audio(let item): item
        case .file(let item): item
        case .gallery(let item): item
        case .emote(let item): item
        case .notice(let item): item
        case .sticker(let item): item
        case .location(let item): item
        case .voice(let item): item
        default: nil
        }
    }
}

/// "Senden fehlgeschlagen · Optionen" with a small mark, under the message: words and a sign, not
/// the colour alone, in a frame that shows it can be tapped (ios#637). VoiceOver reads it right
/// after the message, as a button, and names what it offers.
struct ChatSendFailedMark: View {
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 4) {
                CompoundIcon(\.errorSolid, size: .xSmall, relativeTo: .compound.bodySM)
                    .foregroundStyle(.compound.iconCriticalPrimary)
                // One text, so that it wraps as one in a narrow row.
                Text("\(failed)\(options)")
                    .font(ChatKitStyle.current.fonts.time)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(.compound.bgCriticalSubtle, in: box)
            .overlay { box.strokeBorder(.compound.borderCriticalSubtle, lineWidth: 1) }
            // As high as a finger needs, without moving the rows apart.
            .padding(.vertical, 8)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.vertical, -5)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityLabel(L10n.commonSendingFailed)
        .accessibilityHint("\(L10n.actionRetry), \(L10n.actionRemoveMessage)")
        .accessibilityIdentifier("row-send-failed")
    }

    private var box: RoundedRectangle { RoundedRectangle(cornerRadius: 8) }
    private var failed: Text { Text(L10n.commonSendingFailed).foregroundStyle(.compound.textCriticalPrimary) }
    private var options: Text { Text(verbatim: " · Optionen").fontWeight(.semibold).foregroundStyle(.compound.textPrimary) }
}
