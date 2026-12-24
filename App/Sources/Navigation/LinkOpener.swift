#if BETA_APP
import SafariServices
#endif
import SwiftUI
import UIKit

/// "Links öffnen" on Ich (hub#190): where a link to another site opens, kept on this device.
///
/// **Only the beta app has the choice** (Thorsten, 2026-12-23): an app that shows any website inside
/// itself is rated 16+ in the App Store, and the live app stays at 13+. The browser is compiled in
/// with `BETA_APP` alone (scripts/configure.sh), so the live app holds none and opens Safari.
enum LinkBrowser: String, CaseIterable, Identifiable {
    /// Safari's view inside the app, the default. It has its own button to Safari.
    case inApp
    /// The device's browser, as before hub#190.
    case safari

    static let key = "linkBrowser"

    /// Whether this app has a browser of its own, and so the setting.
    static var isOffered: Bool {
        #if BETA_APP
        true
        #else
        false
        #endif
    }

    var id: String { rawValue }

    var label: String {
        switch self {
        case .inApp: "In der App"
        case .safari: "In Safari"
        }
    }

    /// The stored choice; in the app when none is stored or the value is unknown. Safari where the
    /// setting is not offered, whatever is stored.
    static func stored(in defaults: UserDefaults = .standard, offered: Bool = isOffered) -> LinkBrowser {
        guard offered else { return .safari }
        return defaults.string(forKey: key).flatMap(LinkBrowser.init(rawValue:)) ?? .inApp
    }
}

/// The one place that opens a link that does not lead to a screen of the app (hub#190): from a
/// message, a link's preview card, a picture's caption, a profile, an article, its comments, a
/// video's description or a search hit. Chat links and people come first (`AppModel.open`).
///
/// Privacy: other people's sites only ever open in `SFSafariViewController` or outside the app,
/// never in a web view of ours, so the app cannot see the page, what is typed there or its
/// cookies. Opened addresses are not logged or counted, and the clipboard is not read.
@MainActor
enum LinkOpener {
    enum Route: Equatable {
        /// A way to buy #one: nothing opens (App Review 3.1.3(f), `BlogLinks.isPurchase`).
        case nothing
        /// iOS decides, whatever the setting says: mail, phone, the App Store, Maps, and any site
        /// while the setting is Safari (an installed app that owns the link still gets it).
        case system
        /// A page of the blog: the sheet the app steers (`BlogPageSheet`).
        case blogPage
        /// Another site: the installed app that owns the link, or else Safari's view in the app.
        case inApp
    }

    /// Apple's addresses that stand for an app on the device, not for a page.
    nonisolated static let appleAppHosts: Set<String> = [
        "apps.apple.com", "itunes.apple.com", "testflight.apple.com", "maps.apple.com",
        "music.apple.com", "podcasts.apple.com", "books.apple.com", "tv.apple.com",
    ]

    /// Where `url` goes. Pure, so both values of the setting are tested without a screen.
    static func route(_ url: URL, browser: LinkBrowser) -> Route {
        if BlogLinks.isPurchase(url, blogHost: nil) { return .nothing }
        // Only http and https: SFSafariViewController crashes on any other scheme.
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host()?.lowercased(), !host.isEmpty,
              !appleAppHosts.contains(host), browser == .inApp else { return .system }
        return BlogPageSheet.shows(url) ? .blogPage : .inApp
    }

    /// A page the app itself wants to show (`Router.presentedURL`: the account, a chat link while
    /// signed out) that leaves the app instead: any but the blog's own where there is no browser.
    static func leavesTheApp(_ url: URL, offered: Bool = LinkBrowser.isOffered) -> Bool {
        !offered && ["http", "https"].contains(url.scheme?.lowercased() ?? "") && !BlogPageSheet.shows(url)
    }

    /// What opening does on the device; the tests put their own in.
    struct Actions {
        var system: @MainActor (URL) -> Void
        /// Opens the link in the installed app that owns it (YouTube and the like); false when no
        /// app does. iOS answers this for one link without saying which apps are installed.
        var installedApp: @MainActor (URL) async -> Bool
        var blogPage: @MainActor (URL) -> Void
        var inApp: @MainActor (URL) -> Void

        #if BETA_APP
        private static let browser: @MainActor (URL) -> Void = { present(safariView($0)) }
        #else
        private static let browser: @MainActor (URL) -> Void = { UIApplication.shared.open($0) } // never reached
        #endif

        static let device = Actions(
            system: { UIApplication.shared.open($0) },
            installedApp: { await UIApplication.shared.open($0, options: [.universalLinksOnly: true]) },
            blogPage: { url in present(UIHostingController(rootView: BlogPageSheet(url: url))) },
            inApp: browser)
    }

    static func open(_ url: URL) {
        Task { await open(url, browser: .stored(), actions: .device) }
    }

    static func open(_ url: URL, browser: LinkBrowser, actions: Actions) async {
        switch route(url, browser: browser) {
        case .nothing: break
        case .system: actions.system(url)
        case .blogPage: actions.blogPage(url)
        case .inApp:
            if await !actions.installedApp(url) { actions.inApp(url) }
        }
    }

    #if BETA_APP
    /// Safari's view, the only in-app browser for other people's sites.
    static func safariView(_ url: URL) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(Theme.teal)
        return controller
    }
    #endif

    // MARK: Presenting

    /// The pages opened here: a blog page may have another site's on top.
    private static let pages = NSHashTable<UIViewController>.weakObjects()

    /// Not a page that is closing: the timeline sends its receipt as it appears again.
    private static var openPages: [UIViewController] {
        pages.allObjects.filter { $0.presentingViewController != nil && !$0.isBeingDismissed }
    }

    /// A page opened here covers the app: nothing under it counts as read (`Router.isOnScreen`).
    static var coversTheApp: Bool { !openPages.isEmpty }

    /// Closes them: a push or a chat link from outside opens its place, which they would hide.
    static func close() {
        let open = openPages
        let bottom = open.first { page in !open.contains { $0 === page.presentingViewController } }
        bottom?.presentingViewController?.dismiss(animated: true)
    }

    /// On top of whatever shows: a link may sit in a sheet (a video's description, the comments,
    /// Lizenzen), where a sheet of the main view could not appear.
    private static func present(_ controller: UIViewController) {
        guard let top = topViewController() else { return }
        #if BETA_APP
        if top is SFSafariViewController { return }
        #endif
        top.present(controller, animated: true)
        pages.add(controller)
    }

    private static func topViewController() -> UIViewController? {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
            ?? scenes.first { $0.keyWindow != nil }
        var top = scene?.keyWindow?.rootViewController
        while let presented = top?.presentedViewController, !presented.isBeingDismissed { top = presented }
        return top
    }
}

#if BETA_APP
/// The row on Ich, under Darstellung.
struct LinkBrowserRow: View {
    @AppStorage(LinkBrowser.key) private var browser = LinkBrowser.inApp

    var body: some View {
        MenuSettingRow(title: "Links öffnen", icon: "safari", identifier: "me.links",
                       selection: $browser, label: \.label)
    }
}
#endif
