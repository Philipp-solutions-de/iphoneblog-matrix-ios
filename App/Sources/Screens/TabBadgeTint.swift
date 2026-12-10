import SwiftUI
import UIKit

/// The tab badges' colour follows the selected tab: the #one red while "one" is selected,
/// teal elsewhere (Thorsten's #one tint, 2026-11-20). MainView's UITabBar.appearance() is read
/// once, outside #one, so with "one" selected its unread badge stayed teal beside the red
/// badges of the rooms (2026-12-02). This sets the bar's own appearance on every change.
struct TabBadgeTint: UIViewRepresentable {
    let isOne: Bool

    func makeUIView(context: Context) -> TintView { TintView() }

    func updateUIView(_ view: TintView, context: Context) {
        view.isOne = isOne
        view.apply()
    }

    final class TintView: UIView {
        var isOne = false

        override func didMoveToWindow() {
            super.didMoveToWindow()
            apply()
        }

        func apply() {
            // After SwiftUI has built or updated the bar in this pass.
            DispatchQueue.main.async { [weak self] in
                guard let self, let window,
                      let bar = TabLongPress.HookView.tabBar(from: window.rootViewController) else { return }
                // Red while #one is open, teal elsewhere (Thorsten, 2026-12-10: "pills in one need
                // to be red").
                let colour = UIColor(self.isOne ? Theme.coralButton : Theme.badge)
                let appearance = bar.standardAppearance.copy()
                for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance,
                             appearance.compactInlineLayoutAppearance] {
                    item.normal.badgeBackgroundColor = colour
                    item.selected.badgeBackgroundColor = colour
                }
                bar.standardAppearance = appearance
                bar.scrollEdgeAppearance = appearance
                bar.items?.forEach { $0.badgeColor = colour }
                // The iPad's floating tab bar at the top draws its own badges, red, and takes no
                // appearance: paint them in our colour where they stand (Thorsten, 2026-12-10).
                if window.traitCollection.userInterfaceIdiom == .pad {
                    Self.paintBadges(in: window, colour: colour)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { Self.paintBadges(in: window, colour: colour) }
                }
            }
        }

        /// Every view of a badge in the window: its fill in our colour.
        static func paintBadges(in view: UIView, colour: UIColor) {
            if String(describing: type(of: view)).localizedCaseInsensitiveContains("badge") {
                if view.backgroundColor != nil, view.backgroundColor != .clear { view.backgroundColor = colour }
                for sub in view.subviews where sub.backgroundColor != nil && sub.backgroundColor != .clear {
                    sub.backgroundColor = colour
                }
                (view as? UIImageView)?.tintColor = colour
                view.subviews.compactMap { $0 as? UIImageView }.forEach { $0.tintColor = colour }
            }
            view.subviews.forEach { paintBadges(in: $0, colour: colour) }
        }
    }
}
