import SwiftUI
import UIKit

/// A long press on one tab of the tab bar (Thorsten, 2026-11-17: on "Für dich", everything
/// read). SwiftUI's tab items take no gestures, so this finds the window's UITabBar and adds a
/// long-press recognizer that reacts only over that tab.
///
/// The tab is found by its title under the finger: the iPad's floating bar at the top
/// (`_UIFloatingTabBar`) is no UITabBar, whose frame still says the bottom there, and its tabs are
/// not equally wide (#381). The position is the fallback for a bar that draws no labelled views.
struct TabLongPress: UIViewRepresentable {
    /// The tab's title, as the bar reads it out (the iPad's ends in a space for its badge).
    let title: String
    /// The tab's position in the bar, counted from 0.
    let index: Int
    let action: () -> Void

    func makeUIView(context: Context) -> HookView { HookView() }

    func updateUIView(_ view: HookView, context: Context) {
        view.title = title
        view.index = index
        view.action = action
        view.attach()
    }

    final class HookView: UIView, UIGestureRecognizerDelegate {
        var title = ""
        var index = 0
        var action: () -> Void = {}
        private weak var hookedWindow: UIWindow?

        override func didMoveToWindow() {
            super.didMoveToWindow()
            attach()
        }

        /// On the window, so it works whenever the tab bar appears; it reacts only to a press
        /// that starts on the tab bar, over this tab.
        func attach() {
            guard let window, hookedWindow !== window else { return }
            let press = UILongPressGestureRecognizer(target: self, action: #selector(pressed(_:)))
            press.minimumPressDuration = 0.5
            press.cancelsTouchesInView = false
            press.delegate = self
            window.addGestureRecognizer(press)
            hookedWindow = window
        }

        func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }

        @objc private func pressed(_ press: UILongPressGestureRecognizer) {
            guard press.state == .began, let window = hookedWindow else { return }
            switch Self.tabTitled(title, at: press.location(in: window), in: window) {
            case true?: action(); return
            case false?: return
            case nil: break
            }
            guard let bar = Self.tabBar(from: window.rootViewController),
                  let count = bar.items?.count, count > 0 else { return }
            let point = press.location(in: bar)
            guard bar.bounds.contains(point) else { return }
            let slot = Int(point.x / (bar.bounds.width / CGFloat(count)))
            guard slot == index else { return }
            action()
        }

        /// Whether the press is on the tab with this title: nil when it is on no labelled view of a
        /// tab bar, so the caller falls back to the position.
        static func tabTitled(_ title: String, at point: CGPoint, in window: UIWindow) -> Bool? {
            var labels: [String] = []
            var view = window.hitTest(point, with: nil)
            while let current = view {
                if let text = current.accessibilityLabel, !text.isEmpty { labels.append(text) }
                if current is UITabBar || NSStringFromClass(type(of: current)).contains("TabBar") {
                    // Inside a bar: a label on the way up from the finger (a badge's, the tab's)
                    // names the tab.
                    guard !labels.isEmpty else { break }
                    return labels.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix(title) }
                }
                view = current.superview
            }
            return nil
        }

        /// The tab bar of the tab bar controller SwiftUI's TabView builds.
        static func tabBar(from controller: UIViewController?) -> UITabBar? {
            guard let controller else { return nil }
            if let tabs = controller as? UITabBarController { return tabs.tabBar }
            for child in controller.children { if let bar = tabBar(from: child) { return bar } }
            return tabBar(from: controller.presentedViewController)
        }
    }
}
