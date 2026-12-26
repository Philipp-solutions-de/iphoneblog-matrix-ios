import LinkPresentation
import SwiftUI
import UIKit

/// The share button over a blog page (iphoneblog#219): the system share symbol; a tap opens the
/// system share sheet with the page's public address and title. On iPad the sheet is a popover at
/// the button: SwiftUI's ShareLink in the navigation bar opened it in the middle of the screen
/// (iOS 26), so the sheet is presented here, at the button's view in the window.
struct BlogShareButton: View {
    let share: BlogShare
    /// The button's accessibility identifier: the share sheet finds the button's view by it.
    let id: String

    var body: some View {
        Button {
            ShareSheet.present(share, from: id)
        } label: {
            Label("Teilen", systemImage: "square.and.arrow.up")
        }
        .accessibilityIdentifier(id)
    }
}

/// Presents the system share sheet over whatever shows. A toolbar item is a bar button to UIKit,
/// so SwiftUI hands out no view of it; the sheet finds the button's view in the window by its
/// accessibility identifier, and stands at the window's top right corner if there is none.
@MainActor
enum ShareSheet {
    static func present(_ share: BlogShare, from id: String) {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let window = (scenes.first { $0.activationState == .foregroundActive } ?? scenes.first)?.keyWindow,
              var top = window.rootViewController else { return }
        while let presented = top.presentedViewController, !presented.isBeingDismissed { top = presented }
        let sheet = UIActivityViewController(activityItems: [BlogShareItem(share)], applicationActivities: nil)
        if let popover = sheet.popoverPresentationController {
            if let button = view(with: id, in: window) {
                popover.sourceView = button
                popover.sourceRect = button.bounds
            } else {
                let inset = window.safeAreaInsets
                popover.sourceView = window
                popover.sourceRect = CGRect(x: window.bounds.maxX - inset.right - 44, y: inset.top, width: 44, height: 44)
            }
            popover.permittedArrowDirections = [.up]
        }
        top.present(sheet, animated: true)
    }

    private static func view(with id: String, in view: UIView) -> UIView? {
        if view.accessibilityIdentifier == id, view.window != nil, !view.bounds.isEmpty { return view }
        for subview in view.subviews {
            if let found = Self.view(with: id, in: subview) { return found }
        }
        return nil
    }
}

/// The address to share, with the title as the mail subject and the sheet's heading.
final class BlogShareItem: NSObject, UIActivityItemSource {
    private let share: BlogShare

    init(_ share: BlogShare) { self.share = share }

    func activityViewControllerPlaceholderItem(_ controller: UIActivityViewController) -> Any { share.url }

    func activityViewController(_ controller: UIActivityViewController,
                                itemForActivityType activityType: UIActivity.ActivityType?) -> Any? { share.url }

    func activityViewController(_ controller: UIActivityViewController,
                                subjectForActivityType activityType: UIActivity.ActivityType?) -> String { share.title }

    func activityViewControllerLinkMetadata(_ controller: UIActivityViewController) -> LPLinkMetadata? {
        let metadata = LPLinkMetadata()
        metadata.originalURL = share.url
        metadata.url = share.url
        metadata.title = share.title
        return metadata
    }
}
