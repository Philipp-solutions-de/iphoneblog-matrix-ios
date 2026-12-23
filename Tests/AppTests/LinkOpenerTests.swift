import XCTest
@testable import iphoneblog

/// "Links öffnen" (hub#190): which link goes where, for both values of the setting.
@MainActor
final class LinkOpenerTests: XCTestCase {
    private func route(_ link: String, _ browser: LinkBrowser) -> LinkOpener.Route {
        LinkOpener.route(URL(string: link)!, browser: browser)
    }

    func testOtherSitesFollowTheSetting() {
        for link in ["https://www.apple.com/de/", "http://example.org/", "HTTPS://Example.org/a?b=c",
                     "https://github.com/Philipp-solutions-de/iphoneblog-matrix-ios", "https://youtu.be/abc",
                     "https://stripe.com/de", "https://notpaypal.com/"] {
            XCTAssertEqual(route(link, .inApp), .inApp, link)
            XCTAssertEqual(route(link, .safari), .system, link)
        }
    }

    /// A page of the blog never shows in Safari's view, which would let a reader walk to the
    /// prices (3.1.3(f)): in the app it is the steered sheet.
    func testBlogPagesOpenInTheSteeredSheet() {
        for link in ["https://www.iphoneblog.de/2026/11/14/kw46/", "https://iphoneblog.de/datenschutz/"] {
            XCTAssertEqual(route(link, .inApp), .blogPage, link)
            XCTAssertEqual(route(link, .safari), .system, link)
        }
    }

    func testMailPhoneAndAppleAppsIgnoreTheSetting() {
        for browser in LinkBrowser.allCases {
            for link in ["mailto:test@example.org", "tel:+4900000", "sms:+4900000", "podcast://example.org/feed",
                         "https://apps.apple.com/de/app/id123", "https://itunes.apple.com/de/app/id123",
                         "https://maps.apple.com/?ll=48,12", "javascript:alert(1)", "https:///nohost"] {
                XCTAssertEqual(route(link, browser), .system, "\(link), \(browser)")
            }
        }
    }

    /// App Review 3.1.3(f): a way of buying #one opens nothing, whatever the setting says.
    func testPurchaseLinksOpenNothing() async {
        for browser in LinkBrowser.allCases {
            for link in ["https://buy.stripe.com/00wcN5cFp6SC5Uw7Ut8IU04", "https://www.paypal.com/donate",
                         "https://www.iphoneblog.de/one/", "https://www.iphoneblog.de/konto/"] {
                XCTAssertEqual(route(link, browser), .nothing, "\(link), \(browser)")
                let done = await opened(link, browser, appOwnsIt: true)
                XCTAssertEqual(done, [], "\(link), \(browser)")
            }
        }
    }

    /// A link an installed app owns (YouTube) opens in that app; without one, in the app's browser.
    func testAnInstalledAppGetsItsLink() async {
        let link = "https://www.youtube.com/watch?v=abc"
        let owned = await opened(link, .inApp, appOwnsIt: true)
        XCTAssertEqual(owned, ["app"])
        let free = await opened(link, .inApp, appOwnsIt: false)
        XCTAssertEqual(free, ["inApp"])
        let safari = await opened(link, .safari, appOwnsIt: false)
        XCTAssertEqual(safari, ["system"])
    }

    func testTheChoiceIsStoredAndInTheAppByDefault() throws {
        let suite = "LinkOpenerTests"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        XCTAssertEqual(LinkBrowser.stored(in: defaults, offered: true), .inApp)
        for choice in LinkBrowser.allCases {
            defaults.set(choice.rawValue, forKey: LinkBrowser.key)
            XCTAssertEqual(LinkBrowser.stored(in: defaults, offered: true), choice)
        }
        defaults.set("netscape", forKey: LinkBrowser.key)
        XCTAssertEqual(LinkBrowser.stored(in: defaults, offered: true), .inApp)
        XCTAssertEqual(LinkBrowser.allCases.map(\.label), ["In der App", "In Safari"])
    }

    // MARK: The live app has no browser (Thorsten, 2026-12-23)

    /// The beta app offers the setting, the live app does not: the compile condition and the
    /// profile name the same app.
    func testOnlyTheBetaAppOffersTheBrowser() {
        XCTAssertEqual(LinkBrowser.isOffered, Brand.app == "beta")
        if !LinkBrowser.isOffered { XCTAssertEqual(LinkBrowser.stored(), .safari) }
    }

    /// Where it is not offered, no stored value brings it back, and every page goes to Safari.
    func testWithoutTheSettingEveryPageOpensInSafari() async throws {
        let suite = "LinkOpenerTests.live"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        for value in [nil, "inApp", "safari", "netscape"] {
            defaults.set(value, forKey: LinkBrowser.key)
            let browser = LinkBrowser.stored(in: defaults, offered: false)
            XCTAssertEqual(browser, .safari, value ?? "nothing stored")
            for link in ["https://www.apple.com/de/", "http://example.org/", "https://youtu.be/abc",
                         "https://www.iphoneblog.de/2026/11/14/kw46/"] {
                let done = await opened(link, browser, appOwnsIt: false)
                XCTAssertEqual(done, ["system"], link)
            }
            let purchase = await opened("https://www.iphoneblog.de/one/", browser, appOwnsIt: false)
            XCTAssertEqual(purchase, [])
        }
    }

    /// The pages the app shows by itself: the blog's stay in the steered sheet in both apps; the
    /// account page and the web chat leave the live app.
    func testOnlyTheBlogsPagesStayInAnAppWithoutTheBrowser() {
        for link in ["https://www.iphoneblog.de/regeln/", "https://www.iphoneblog.de/datenschutz/", "https://www.iphoneblog.de/impressum/"] {
            XCTAssertFalse(LinkOpener.leavesTheApp(URL(string: link)!, offered: false), link)
        }
        for link in ["https://auth.example.org/account/", "https://chat.example.org/r/a"] {
            XCTAssertTrue(LinkOpener.leavesTheApp(URL(string: link)!, offered: false), link)
            XCTAssertFalse(LinkOpener.leavesTheApp(URL(string: link)!, offered: true), link)
        }
        XCTAssertFalse(LinkOpener.leavesTheApp(URL(string: "mailto:test@example.org")!, offered: false))
    }

    /// What `LinkOpener.open` did with the link.
    private func opened(_ link: String, _ browser: LinkBrowser, appOwnsIt: Bool) async -> [String] {
        var done: [String] = []
        let actions = LinkOpener.Actions(
            system: { _ in done.append("system") },
            installedApp: { _ in
                if appOwnsIt { done.append("app") }
                return appOwnsIt
            },
            blogPage: { _ in done.append("blogPage") },
            inApp: { _ in done.append("inApp") })
        await LinkOpener.open(URL(string: link)!, browser: browser, actions: actions)
        return done
    }
}
