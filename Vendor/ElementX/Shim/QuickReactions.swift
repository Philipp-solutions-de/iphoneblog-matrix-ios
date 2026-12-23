//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A message's quick reactions, as the web chat's bar (chat-web src/ui.tsx, QUICK; Thorsten,
// 2026-12-07): three fixed reactions, 👍 👀 🙌, in that order, then "Reaktion hinzufügen", which
// opens the full emoji picker. A fixed set, not the recently used ones, so the app and the web
// offer the same three. The keys are the web's exactly (👍 without a variation selector), so a
// 👍 from the app and one from the web count as the same reaction. Shown in the message's menu
// (long press, left swipe) and in the popover of the reaction button on the message's header.
//
// In the menu, which is as wide as the screen, the free space behind the three shows the emoji
// this person reacts with most, as many as fit (hub#154). Not the last used ones: the row would
// change after every reaction. The popover is as wide as its three and has no free space.

import Compound
import SwiftUI
import UIKit

public enum QuickReactions {
    /// The web chat's QUICK, same emoji, same order.
    nonisolated public static let keys = ["👍", "👀", "🙌"]
    /// Apple's minimum tap target.
    nonisolated public static let minTarget: CGFloat = 44
    nonisolated public static let addLabel = "Reaktion hinzufügen"

    /// VoiceOver, in German as the web's aria-label ("Mit 👍 reagieren").
    nonisolated public static func label(for key: String, reacted: Bool) -> String {
        reacted ? "Reaktion mit \(key) entfernen" : "Mit \(key) reagieren"
    }

    nonisolated static let spacing: CGFloat = 4
    /// How far a button's target reaches beyond its place, into half the gap to the next one:
    /// iOS draws a half-height sheet at about 96 % (measured on a 375 pt iPhone, iOS 27), where
    /// 44 pt would be 42.
    nonisolated static let reach: CGFloat = spacing / 2

    /// The emoji for `room` more places behind the fixed ones. `used`: what this person has
    /// reacted with on this device, the most used first. Left out: the fixed ones and an emoji
    /// already in the row, in any skin tone, and a reaction that is no emoji (some clients and
    /// the Slack import send words, and a tap on one counts too).
    nonisolated static func mostUsed(_ used: [String], room: Int) -> [String] {
        var shown = Set(keys.map(base))
        let others = used.filter { isEmoji($0) && shown.insert(base($0)).inserted }
        return Array(others.prefix(max(0, room)))
    }

    /// How many more buttons fit into `width` with the fixed ones and the add button, given the
    /// widths of an emoji's button and of the add button. 0 while they are not measured.
    nonisolated static func room(width: CGFloat, emoji: CGFloat, add: CGFloat) -> Int {
        guard width > 0, emoji > 0, add > 0 else { return 0 }
        let fixed = CGFloat(keys.count) * (emoji + spacing) + add
        return max(0, Int((width - fixed) / (emoji + spacing)))
    }

    /// The emoji without its skin tone and variation selector: 👍🏽 is a 👍, ❤️ a ❤.
    nonisolated private static func base(_ emoji: String) -> String {
        String(String.UnicodeScalarView(emoji.unicodeScalars.filter { !$0.properties.isEmojiModifier && $0.value != 0xFE0F }))
    }

    nonisolated private static func isEmoji(_ key: String) -> Bool {
        guard key.count == 1, let first = key.unicodeScalars.first, first.properties.isEmoji else { return false }
        // Digits, # and * are emoji characters too, but show as one only with the selector.
        return first.value >= 0x203C || key.unicodeScalars.contains { $0.value == 0xFE0F }
    }
}

/// 👍 👀 🙌 and the add-reaction button, left to right, each at least 44 × 44 pt. With `mostUsed`
/// the bar takes the width it is offered and puts as many of them as fit before the add button.
struct QuickReactionBar: View {
    /// This person's reactions, the most used first.
    var mostUsed: [String] = []
    let hasReacted: (String) -> Bool
    let react: (String) -> Void
    let addReaction: () -> Void

    @State private var width: CGFloat = 0
    @State private var emojiWidth: CGFloat = 0
    @State private var addWidth: CGFloat = 0

    var body: some View {
        if mostUsed.isEmpty {
            row([])
        } else {
            VStack(alignment: .leading, spacing: 0) {
                // The width on offer, on a view of its own: the row's own width follows from it.
                Color.clear.frame(height: 0)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                row(QuickReactions.mostUsed(mostUsed, room: QuickReactions.room(width: width, emoji: emojiWidth, add: addWidth)))
            }
        }
    }

    private func row(_ more: [String]) -> some View {
        HStack(spacing: QuickReactions.spacing) {
            ForEach(QuickReactions.keys, id: \.self) { key in
                button(key)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { emojiWidth = $0 }
                    .accessibilityIdentifier("quick-reaction")
            }
            ForEach(more, id: \.self) { key in
                button(key)
                    .accessibilityIdentifier("most-used-reaction")
            }
            Button(action: addReaction) {
                CompoundIcon(\.reactionAdd, size: .medium, relativeTo: .compound.headingLG)
                    .foregroundColor(.compound.iconSecondary)
                    .frame(minWidth: QuickReactions.minTarget, minHeight: QuickReactions.minTarget)
                    .padding(QuickReactions.reach)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(-QuickReactions.reach)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { addWidth = $0 }
            .accessibilityLabel(QuickReactions.addLabel)
            .accessibilityIdentifier("add-reaction")
        }
    }

    private func button(_ key: String) -> some View {
        Button { react(key) } label: {
            Text(key)
                .font(.compound.headingLG)
                .frame(minWidth: QuickReactions.minTarget, minHeight: QuickReactions.minTarget)
                .background(Circle().fill(hasReacted(key) ? Color.compound.bgActionPrimaryRest : .clear))
                .padding(QuickReactions.reach)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .padding(-QuickReactions.reach)
        .accessibilityLabel(QuickReactions.label(for: key, reacted: hasReacted(key)))
        .accessibilityAddTraits(hasReacted(key) ? .isSelected : [])
    }
}

/// The header button's popover with the bar. Presented by UIKit from the top screen, not by the
/// row's SwiftUI `.popover`: the timeline redraws its rows while it settles and when messages or
/// reactions arrive, and a row's popover closed with it (ReactionsUITests saw it vanish).
@MainActor
enum QuickReactionPopover {
    static func present(at rect: CGRect,
                        hasReacted: @escaping (String) -> Bool,
                        react: @escaping (String) -> Void,
                        addReaction: @escaping () -> Void) {
        guard let window = UIApplication.shared.connectedScenes
            .compactMap({ ($0 as? UIWindowScene)?.keyWindow }).first,
            var top = window.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }

        weak var shown: UIViewController?
        let bar = QuickReactionBar(hasReacted: hasReacted) { key in
            shown?.dismiss(animated: true)
            react(key)
        } addReaction: {
            // The picker's sheet only once the popover is gone, or it finds one still presented.
            if let shown { shown.dismiss(animated: true, completion: addReaction) } else { addReaction() }
        }
        .padding(6)
        let controller = UIHostingController(rootView: bar)
        controller.modalPresentationStyle = .popover
        controller.preferredContentSize = controller.sizeThatFits(in: CGSize(width: 400, height: 200))
        if let popover = controller.popoverPresentationController {
            popover.sourceView = window
            popover.sourceRect = rect
            popover.permittedArrowDirections = [.up, .down]
            popover.delegate = PopoverStaysPopover.shared
        }
        shown = controller
        top.present(controller, animated: true)
    }
}

/// A popover on the iPhone too, not a full sheet.
private final class PopoverStaysPopover: NSObject, UIPopoverPresentationControllerDelegate {
    static let shared = PopoverStaysPopover()

    func adaptivePresentationStyle(for controller: UIPresentationController,
                                   traitCollection: UITraitCollection) -> UIModalPresentationStyle {
        .none
    }
}
