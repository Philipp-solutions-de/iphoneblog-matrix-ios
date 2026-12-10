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
            }
        }

        /// A tab's badge colour, by the tab's title: "one" (the #one tab) red, the others teal.
        static func colour(forTab title: String?) -> UIColor {
            UIColor(title == Self.oneTitle ? Theme.oneAccent : Theme.badge)
        }

        /// MainView's title of the #one tab.
        static let oneTitle = "one"
    }
}
