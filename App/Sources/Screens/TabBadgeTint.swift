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
                // Every count teal, the one tab's too (Kyrios, 2026-12-05); red was #111's.
                let colour = UIColor(Theme.badge)
                let appearance = bar.standardAppearance.copy()
                for item in [appearance.stackedLayoutAppearance, appearance.inlineLayoutAppearance,
                             appearance.compactInlineLayoutAppearance] {
                    item.normal.badgeBackgroundColor = colour
                    item.selected.badgeBackgroundColor = colour
                }
                bar.standardAppearance = appearance
                bar.scrollEdgeAppearance = appearance
                bar.items?.forEach { $0.badgeColor = colour }
            }
        }
    }
}
