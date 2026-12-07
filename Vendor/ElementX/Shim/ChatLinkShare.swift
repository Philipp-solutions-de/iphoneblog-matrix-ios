//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// "Link teilen" in a message's menu and a thread row's menu (iOS #238): the message's link
// (ChatKitLinks.message, the app's own form on chat.iphoneblog.de) in the system share sheet.
// TimelineInteractionHandler (patch) and ChatThreadsListView call it.

import SwiftUI
import UIKit

@MainActor
enum ChatLinkShare {
    /// The link of a message, or nil when the app set no link builder.
    static func url(roomID: String, alias: String?, eventID: String) -> URL? {
        ChatKitLinks.message?(roomID, alias, eventID)
    }

    static func present(_ url: URL) {
        let controller = UIActivityViewController(activityItems: [url], applicationActivities: nil)
        // The action comes from a menu that is still closing; a sheet presented on it now never
        // shows (ChatTextSelection). Wait until nothing is being dismissed.
        Task { @MainActor in
            for _ in 0..<20 {
                if let top = topViewController(), !top.isBeingDismissed, top.transitionCoordinator == nil {
                    show(controller, on: top)
                    return
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            if let top = topViewController() { show(controller, on: top) }
        }
    }

    private static func show(_ controller: UIActivityViewController, on top: UIViewController) {
        // On the iPad the sheet is a popover and needs a place: the middle of the screen.
        if let popover = controller.popoverPresentationController {
            popover.sourceView = top.view
            popover.sourceRect = CGRect(x: top.view.bounds.midX, y: top.view.bounds.midY, width: 0, height: 0)
            popover.permittedArrowDirections = []
        }
        top.present(controller, animated: true)
    }

    private static func topViewController() -> UIViewController? {
        var top = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}
