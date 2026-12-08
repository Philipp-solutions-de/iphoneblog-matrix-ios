//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A message's quick reactions, as the web chat's bar (chat-web src/ui.tsx, QUICK; Thorsten,
// 2026-12-07): three fixed reactions, 👍 👀 🙌, in that order, then "Reaktion hinzufügen", which
// opens the full emoji picker. A fixed set, not the recently used ones, so the app and the web
// offer the same three. The keys are the web's exactly (👍 without a variation selector), so a
// 👍 from the app and one from the web count as the same reaction. Shown in the message's menu
// (long press, left swipe) and in the popover of the reaction button on the message's header.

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
}

/// 👍 👀 🙌 and the add-reaction button, left to right, each at least 44 × 44 pt.
struct QuickReactionBar: View {
    let hasReacted: (String) -> Bool
    let react: (String) -> Void
    let addReaction: () -> Void

    var body: some View {
        HStack(spacing: 4) {
            ForEach(QuickReactions.keys, id: \.self) { key in
                Button { react(key) } label: {
                    Text(key)
                        .font(.compound.headingLG)
                        .frame(minWidth: QuickReactions.minTarget, minHeight: QuickReactions.minTarget)
                        .background(Circle().fill(hasReacted(key) ? Color.compound.bgActionPrimaryRest : .clear))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(QuickReactions.label(for: key, reacted: hasReacted(key)))
                .accessibilityAddTraits(hasReacted(key) ? .isSelected : [])
                .accessibilityIdentifier("quick-reaction")
            }
            Button(action: addReaction) {
                CompoundIcon(\.reactionAdd, size: .medium, relativeTo: .compound.headingLG)
                    .foregroundColor(.compound.iconSecondary)
                    .frame(minWidth: QuickReactions.minTarget, minHeight: QuickReactions.minTarget)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(QuickReactions.addLabel)
            .accessibilityIdentifier("add-reaction")
        }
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
