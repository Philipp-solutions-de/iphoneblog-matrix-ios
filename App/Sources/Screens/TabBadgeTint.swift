import SwiftUI
import UIKit

/// The tab badges' colour follows the selected tab: the #one red while "one" is selected,
/// teal elsewhere (Thorsten's #one tint, 2026-11-20). MainView's UITabBar.appearance() is read
/// once, outside #one, so with "one" selected its unread badge stayed teal beside the red
/// badges of the rooms (2026-12-02). This sets the bar's own appearance on every change.
struct TabBadgeTint: UIViewRepresentable {
    let isOne: Bool
    /// The counts shown: a change repaints, as the iPad's bar draws a new badge in its own red.
    var counts = ""
    /// The iPad: Threads or "Direkt" has a mark, chat news and so red (ios#551).
    var chatMarked = false

    func makeUIView(context: Context) -> TintView { TintView() }

    func updateUIView(_ view: TintView, context: Context) {
        view.isOne = isOne
        view.chatMarked = chatMarked
        view.apply()
    }

    final class TintView: UIView {
        var isOne = false, chatMarked = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            // After SwiftUI has built or updated the bar in this pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window,
                      let bar = TabLongPress.HookView.tabBar(from: window.rootViewController) else { return }
                // Every count teal, but the one tab's own badge red (#306, 2026-12-09: no teal
                // on the #one tab); other tabs keep theirs.
                let colour = Self.colour(forTab: nil)
                let appearance = bar.standardAppearance.copy()
                for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance,
                             appearance.compactInlineLayoutAppearance] {
                    item.normal.badgeBackgroundColor = colour
                    item.selected.badgeBackgroundColor = colour
                }
                bar.standardAppearance = appearance
                bar.scrollEdgeAppearance = appearance
                for tab in bar.items ?? [] {
                    let own = Self.colour(forTab: tab.title)
                    tab.badgeColor = own
                    // The item's own appearance too: the bar's appearance would paint it teal.
                    let mine = appearance.copy()
                    for item in [mine.stackedLayoutAppearance, mine.inlineLayoutAppearance, mine.compactInlineLayoutAppearance] {
                        item.normal.badgeBackgroundColor = own
                        item.selected.badgeBackgroundColor = own
                    }
                    tab.standardAppearance = mine
                    tab.scrollEdgeAppearance = mine
                }
                // The iPad's floating tab bar at the top draws its own badges, red, and takes no
                // appearance: paint them teal where they stand (Thorsten, 2026-12-10).
                // Teal there but for the chat's: the iPad has no #one tab, and the Mediathek shows no
                // count (Thorsten, 2026-12-10: never iOS's own red). Again over the next seconds, as the
                // bar draws a badge late and animates it in.
                if LayoutMode.onPad {
                    for delay in [0.0, 0.3, 0.8, 1.6, 3.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
                            guard let self, let window else { return }
                            Self.paintBadges(in: window, colour: colour, chat: chatMarked ? UIColor(Theme.oneRed) : colour)
                        }
                    }
                }
            }
        }

        /// A tab's badge colour, by the tab's title: "one" (the #one tab) red, the others teal.
        static func colour(forTab title: String?) -> UIColor {
            UIColor(title == Self.oneTitle ? Theme.oneAccent : Theme.badge)
        }

        /// "Direkt" is empty in a build without direct messages.
        private static let chatTitles = ["Threads", DirectMessagesTexts.title].filter { !$0.isEmpty }

        /// Every badge in the window: its fill in our colour, those of the chat (Threads and
        /// "Direkt") in `chat`.
        static func paintBadges(in window: UIView, colour: UIColor, chat: UIColor) {
            for badge in badges(in: window) {
                let title = title(beside: badge) ?? ""
                paintFill(of: badge, colour: chatTitles.contains(where: title.hasPrefix) ? chat : colour)
            }
        }

        /// The title of the tab a badge stands on: the nearest text around it that is not its own.
        private static func title(beside badge: UIView) -> String? {
            func text(in view: UIView) -> String? {
                if view === badge { return nil }
                if let text = (view as? UILabel)?.text, !text.isEmpty { return text }
                return view.subviews.lazy.compactMap(text).first
            }
            var around = badge.superview
            while let view = around {
                if let title = text(in: view) { return title }
                around = view.superview
            }
            return nil
        }

        private static func badges(in view: UIView) -> [UIView] {
            // SwiftUI's hosting views name what they hold, TabBadgeTint too ("…Host<…TabBadgeTint>").
            let name = String(describing: type(of: view))
            if name.localizedCaseInsensitiveContains("badge"), !name.contains("<") { return view.isHidden ? [] : [view] }
            return view.subviews.flatMap(badges)
        }

        /// A badge and all it holds: every coloured fill, layer and image in our colour; its text
        /// stays white. A fill left red under ours blended to a dark red (2026-12-10).
        private static func paintFill(of view: UIView, colour: UIColor) {
            if view is UILabel { return }
            if let fill = view.backgroundColor, fill != .clear, fill.cgColor.alpha > 0 { view.backgroundColor = colour }
            if let fill = view.layer.backgroundColor, fill.alpha > 0 { view.layer.backgroundColor = colour.cgColor }
            view.layer.compositingFilter = nil
            view.tintColor = colour
            if let image = view as? UIImageView, let picture = image.image, picture.renderingMode != .alwaysTemplate {
                image.image = picture.withRenderingMode(.alwaysTemplate)
            }
            view.subviews.forEach { paintFill(of: $0, colour: colour) }
        }

        /// MainView's title of the #one tab.
        static let oneTitle = "one"
    }
}
