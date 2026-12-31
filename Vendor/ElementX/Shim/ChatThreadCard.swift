//
// Copyright 2026 Philipp Solutions. All rights reserved.
//

import SwiftUI

/// One thread, the same card wherever a thread shows (Thorsten, 2026-12-06, design A2, canvas
/// "Threads – eine Darstellung für alle Stellen"): a grey card with radius 12, the two-bubble
/// icon in teal before the name, and the footer "avatars · N Antworten · neu · time ›". Its
/// densities:
/// - `.detailed` (lists without context): room and why on top, the name (or the start post),
///   the footer. No latest reply: name and metadata are enough (Thorsten, 2026-12-06).
/// - `.compact` (the list's other view): two lines, name or start post with the time, then the
///   footer with the room.
/// - `.inline` (under the start post in a room): name and footer; without a name one line, the
///   footer alone, since the message above it is the content.
/// Without a name there is no placeholder: the start post stands where the name would, in
/// regular weight, and the icon moves into the footer. New replies tint the card teal.
struct ChatThreadCard<Avatars: View>: View {
    enum Density: String { case detailed, compact, inline }

    let density: Density
    /// "#allgemein · von Kyrios" (detailed), "#allgemein" (compact); none inline.
    var context: String?
    /// The last activity: top right in a list, in the footer inline.
    var time: String?
    var name: String?
    /// The start post, for a thread without a name in a list (a pill text, so any view).
    var root: AnyView?
    let count: Int
    /// In place of "n Antworten": "Antworten" while the count is not known yet (#188).
    var countText: String?
    /// What is new in it (ios#551): the red dot inline, "N neu" in a list, the red pill with their
    /// number for mentions.
    var mark: ChatNews.Mark = .none
    /// For the list's "N neu"; zero (not known yet, or only marked "ungelesen"): "neu" alone.
    var newCount = 0
    /// The thread's step in a list: its sign beside the context, and a quieter name when muted.
    var step: ChatStep?
    private var nameColor: Color { step == .muted ? style.colors.ink3 : style.colors.ink }
    private var isUnread: Bool { mark != .none }
    @ViewBuilder var avatars: () -> Avatars

    private var style: ChatKitStyle { ChatKitStyle.current }
    private var corner: CGFloat { 12 }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(isUnread ? style.colors.accentSoft.opacity(0.55) : style.colors.surface))
            .overlay(RoundedRectangle(cornerRadius: corner, style: .continuous)
                .strokeBorder(isUnread ? style.colors.accent.opacity(0.22) : style.colors.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: corner, style: .continuous))
    }

    @ViewBuilder private var content: some View {
        switch density {
        case .detailed:
            VStack(alignment: .leading, spacing: 6) {
                if context != nil || time != nil { topLine }
                if let name {
                    named(name, size: 16)
                } else if let root {
                    root.font(.system(size: 15)).foregroundStyle(nameColor).lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                footer(icon: name == nil, time: nil, room: nil)
            }
            .padding(.vertical, 11)
            .padding(.horizontal, 13)
        case .compact:
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Group {
                        if let name {
                            Text(name).font(.system(size: 15, weight: .bold))
                        } else if let root {
                            root.font(.system(size: 15))
                        }
                    }
                    .foregroundStyle(nameColor)
                    .lineLimit(1)
                    ChatStepSign(step: step).foregroundStyle(style.colors.ink3)
                    Spacer(minLength: 4)
                    if let time { Text(time).font(.system(size: 12)).foregroundStyle(style.colors.ink3).lineLimit(1) }
                }
                footer(icon: true, time: nil, room: context, avatars: false)
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 12)
        case .inline:
            if let name {
                VStack(alignment: .leading, spacing: 7) {
                    named(name, size: 15)
                    footer(icon: false, time: time, room: nil)
                }
                .padding(.vertical, 11)
                .padding(.horizontal, 13)
            } else {
                footer(icon: true, time: time, room: nil)
                    .padding(.vertical, 8)
                    .padding(.horizontal, 12)
            }
        }
    }

    private var topLine: some View {
        HStack(spacing: 6) {
            if let context {
                Text(context).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            ChatStepSign(step: step)
            Spacer(minLength: 4)
            if let time { Text(time).font(.system(size: 12)).lineLimit(1) }
        }
        .foregroundStyle(style.colors.ink3)
    }

    private func named(_ name: String, size: CGFloat) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            ChatThreadCardIcon(size: 17)
            Text(name)
                .font(.system(size: size, weight: .bold))
                .foregroundStyle(nameColor)
                .lineLimit(2)
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func footer(icon: Bool, time: String?, room: String?, avatars showAvatars: Bool = true) -> some View {
        HStack(spacing: 8) {
            if icon { ChatThreadCardIcon(size: 15) }
            // One size at every text size: a picture would grow with it (`LoadableAvatarImage`), the letters
            // beside it and `faceHeight` do not, and the card got taller as the picture's face came (ios#608).
            if showAvatars { HStack(spacing: -6) { avatars() }.dynamicTypeSize(.large) }
            Text(countText ?? ChatKitStrings.replies(count))
                .font(.system(size: density == .compact ? 13 : 14, weight: .bold))
                .foregroundStyle(style.colors.accent)
                .lineLimit(1)
                .layoutPriority(1)
            if case .mentions = mark {
                NewsMark(mark: mark, font: 11).accessibilityElement(children: .ignore)
                    .accessibilityLabel(mark.spoken ?? "").accessibilityIdentifier("thread.new")
            } else if density == .inline {
                NewsMark(mark: mark, dot: 8)
            } else if isUnread {
                Text(newCount > 0 ? "\(newCount) neu" : "neu")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 1)
                    .background(style.colors.news, in: Capsule())
                    .lineLimit(1)
                    .accessibilityIdentifier("thread.new")
            }
            // In the room the card has no line above for it.
            if density == .inline { ChatStepSign(step: step) }
            if let room { Text("· \(room)").lineLimit(1) }
            if let time { Text(time).lineLimit(1) }
            Spacer(minLength: 0)
            if density != .compact {
                Image(systemName: "chevron.right")
                    .font(.system(size: 12, weight: .semibold))
                    .accessibilityHidden(true)
            }
        }
        .font(.system(size: 13))
        .foregroundStyle(style.colors.ink3)
        // As tall with no face yet as with three, so a face that loads late moves nothing (ios#608).
        .frame(minHeight: showAvatars ? Self.faceHeight : nil)
    }

    /// The faces' height (ChatKitStyle.Metrics.summaryAvatar), kept from the first drawing on.
    static var faceHeight: CGFloat { ChatKitStyle.current.metrics.summaryAvatar }
}

/// The two-bubble mark of a thread, in teal.
struct ChatThreadCardIcon: View {
    let size: CGFloat
    var body: some View {
        Image(systemName: "bubble.left.and.bubble.right")
            .font(.system(size: size * 0.82, weight: .medium))
            .foregroundStyle(ChatKitStyle.current.colors.accent)
            .accessibilityHidden(true)
    }
}
