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
    /// The iPad: Threads has a mark, chat news and so red (ios#551). It stands left of Für dich.
    var redFirst = false

    func makeUIView(context: Context) -> TintView { TintView() }

    func updateUIView(_ view: TintView, context: Context) {
        view.isOne = isOne
        view.redFirst = redFirst
        view.apply()
    }

    final class TintView: UIView {
        var isOne = false, redFirst = false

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
                // Teal there but for Threads: the iPad has no #one tab, and the Mediathek shows no
                // count (Thorsten, 2026-12-10: never iOS's own red). Again over the next seconds, as the
                // bar draws a badge late and animates it in.
                if LayoutMode.onPad {
                    for delay in [0.0, 0.3, 0.8, 1.6, 3.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self, weak window] in
                            guard let self, let window else { return }
                            Self.paintBadges(in: window, colour: colour, first: redFirst ? UIColor(Theme.oneRed) : colour)
                        }
                    }
                }
            }
        }

        /// A tab's badge colour, by the tab's title: "one" (the #one tab) red, the others teal.
        static func colour(forTab title: String?) -> UIColor {
            UIColor(title == Self.oneTitle ? Theme.oneAccent : Theme.badge)
        }

        /// Every badge in the window: its fill in our colour, the leftmost one's in `first`.
        static func paintBadges(in window: UIView, colour: UIColor, first: UIColor) {
            let badges = badges(in: window).sorted { $0.convert($0.bounds, to: window).minX < $1.convert($1.bounds, to: window).minX }
            for (index, badge) in badges.enumerated() { paintFill(of: badge, colour: index == 0 ? first : colour) }
        }

        private static func badges(in view: UIView) -> [UIView] {
            if String(describing: type(of: view)).localizedCaseInsensitiveContains("badge") { return view.isHidden ? [] : [view] }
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
