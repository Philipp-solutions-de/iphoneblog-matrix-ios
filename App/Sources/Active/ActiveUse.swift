//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only

import UIKit

/// Tells of every touch and every key, for "in use" (hub#237). It hears touches in each window through a
/// recognizer that gives up at once, so it takes none from anyone.
@MainActor
final class ActiveUse {
    static let shared = ActiveUse()
    var onUse: (() -> Void)?
    private var watches: [NSObjectProtocol] = []

    func start(_ onUse: @escaping () -> Void) {
        self.onUse = onUse
        guard watches.isEmpty else { return }
        for scene in UIApplication.shared.connectedScenes { (scene as? UIWindowScene)?.windows.forEach(listen) }
        watch(UIWindow.didBecomeKeyNotification) { [weak self] in ($0 as? UIWindow).map { self?.listen($0) } }
        // The keyboard is a window of its own.
        for name in [UITextView.textDidChangeNotification, UITextField.textDidChangeNotification] {
            watch(name) { [weak self] _ in self?.onUse?() }
        }
    }

    private func watch(_ name: Notification.Name, _ heard: @escaping @MainActor (Any?) -> Void) {
        watches.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { note in
            nonisolated(unsafe) let object = note.object
            MainActor.assumeIsolated { heard(object) }
        })
    }

    private func listen(_ window: UIWindow) {
        guard window.gestureRecognizers?.contains(where: { $0 is TouchWatch }) != true else { return }
        window.addGestureRecognizer(TouchWatch { [weak self] in self?.onUse?() })
    }
}

private final class TouchWatch: UIGestureRecognizer {
    private let heard: () -> Void

    init(_ heard: @escaping () -> Void) {
        self.heard = heard
        super.init(target: nil, action: nil)
        cancelsTouchesInView = false
        delaysTouchesEnded = false
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        heard()
        state = .failed
    }
}
