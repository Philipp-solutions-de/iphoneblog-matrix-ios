import Combine
import OSLog
import SwiftUI
import WebKit

/// The Blog tab: the blog itself as WordPress's app view (`?app=1`: no banner, header, menu,
/// footer; a "Diskussion" link under each article). A tap on that link opens the article's
/// discussion natively, with Back. Links that leave the blog open in Safari.
/// 2026-11-14_interfaces.md, "Blog app view (WordPress PR #274)".
struct BlogTab: View {
    @ObservedObject var router: Router
    /// Nil while signed out.
    let session: ChatSession?
    /// One web view for the app's life (AppModel.blogWeb): switching tabs, signing in or
    /// opening a discussion never reloads the page the reader is on.
    @ObservedObject var web: BlogWebModel

    var body: some View {
        NavigationStack(path: $router.blogPath) {
            BlogHome(web: web)
                // The logo sits in the navigation bar: a bar on both the blog and the discussion
                // keeps the system back button where it belongs during a back swipe (Philip,
                // 2026-11-20). The title is what that button says; the button keeps the edge swipe.
                .navigationTitle("Blog")
                .navigationBarTitleDisplayMode(.inline)
                .navigationDestination(for: Router.DiscussionRoute.self) { route in
                    DiscussionView(route: route, session: session, router: router)
                        .miniPlayerRoom(router)
                }
        }
        .onAppear {
            web.openDiscussion = { [weak router] article in router?.blogPath.append(.article(article)) }
            web.commentsFooter = { [weak router] article, resized in
                guard let router else { return nil }
                return AnyView(ArticleComments(article: article, router: router, resized: resized))
            }
            BlogMedia.openEpisode = { [weak router] episode in router?.openEpisode(episode) }
            openRequestedPage()
        }
        // Unread articles: a dot on their cards (ios#414); the tab looks for new ones.
        .onReceive(session?.articleReads.$unreadKeys.eraseToAnyPublisher() ?? Just([]).eraseToAnyPublisher()) { keys in
            web.showUnread(keys)
        }
        .onAppear { session?.articleReads.reload() }
        // A post from the search: shown here, on the blog the tab shows (www's address on beta
        // becomes beta's).
        .onChange(of: router.blogPageRequest) { _, _ in openRequestedPage() }
        // Signed in: the web view gets the member's WordPress session (#one articles open);
        // signed out: WordPress's cookies go too.
        .task(id: session?.userID) {
            web.setMember(session.map { session in
                BlogWebModel.Member(userID: session.userID,
                                    token: { try? session.client.session().accessToken },
                                    refresh: { _ = try? await session.client.displayName() })
            })
        }
    }

    private func openRequestedPage() {
        guard let page = router.blogPageRequest else { return }
        router.blogPageRequest = nil
        web.open(BlogLinks.onBlog(page, start: web.start))
    }

    /// beta.iphoneblog.de while the app view is tested, www once it is live (brand.env).
    static var startURL: URL {
        #if DEBUG
        if let override = ProcessInfo.processInfo.environment["IPHONEBLOG_BLOG_WEB"], let url = URL(string: override) {
            return url
        }
        #endif
        return URL(string: Brand.blogWebURL)! // swiftlint:disable:this force_unwrapping
    }
}

/// The logo bar on top (preview "Blog tab"), the blog below, and what shows while it loads
/// or when it cannot.
private struct BlogHome: View {
    @ObservedObject var web: BlogWebModel
    /// The mini player over the page's end: the web view's own inset does not take the tab's
    /// extra safe area (MiniPlayerRoom), so its room is added here (#203, Kyrios 2026-12-07).
    @ObservedObject private var players = EpisodePlayers.shared
    @Environment(\.horizontalSizeClass) private var sizeClass

    private var miniPlayer: CGFloat { players.nowPlaying == nil ? 0 : MiniPlayerHost.room }

    var body: some View {
        // The page runs on under the tab bar, so it shows through the glass; the reader that
        // measures the bar (it keeps the safe area) gives the page that much room at its end, or
        // "Ältere Artikel" stayed under the bar (#203).
        GeometryReader { proxy in
            BlogWebView(model: web)
                .ignoresSafeArea(edges: .bottom)
                .onAppear { web.setBottomBar(proxy.safeAreaInsets.bottom, miniPlayer: miniPlayer) }
                .onChange(of: proxy.safeAreaInsets.bottom) { _, bar in web.setBottomBar(bar, miniPlayer: miniPlayer) }
                .onChange(of: miniPlayer) { _, room in web.setBottomBar(proxy.safeAreaInsets.bottom, miniPlayer: room) }
        }
            .background(Theme.background)
            .overlay {
                switch web.phase {
                case .loading:
                    ProgressView()
                case .failed:
                    ContentUnavailableView {
                        Label("Blog nicht erreichbar", systemImage: "wifi.slash")
                    } description: {
                        Text("Die Seite lässt sich gerade nicht laden.")
                    } actions: {
                        Button("Nochmal versuchen") { web.retry() }
                            .buttonStyle(.borderedProminent)
                            .tint(Theme.teal)
                    }
                    .background(Theme.background)
                case .ready:
                    EmptyView()
                }
            }
            .toolbar {
                // The iPad's wide layout has no logo to lead home, so an article gets a back
                // chevron for the page's history (ios#371). The iPhone keeps the logo alone.
                ToolbarItem(placement: .topBarLeading) {
                    if MediathekLayout.applies(sizeClass) && web.showsBack {
                        Button { web.goBack() } label: {
                            Image(systemName: "chevron.backward")
                        }
                        .accessibilityLabel("Zurück")
                        .accessibilityIdentifier("blog.back")
                    }
                }
                // No logo on the iPad's wide layout: the tab bar above names the blog already
                // (Thorsten, 2026-12-10). The bar stays, for its room and the back button.
                ToolbarItem(placement: .principal) {
                    if !MediathekLayout.applies(sizeClass) {
                    Button { web.goHome() } label: {
                        Image("Logo")
                            .resizable()
                            .scaledToFit()
                            .frame(width: Theme.BlogBar.logo, height: Theme.BlogBar.logo)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("iPhoneBlog.de, zum Anfang")
                    }
                }
            }
            .toolbarBackground(Theme.background, for: .navigationBar)
            .toolbarBackground(.visible, for: .navigationBar)
    }
}

/// The values of the logo bar. Theme.swift belongs to the navigation shell; these move there
/// when it next changes.
extension Theme {
    enum BlogBar {
        static let logo: CGFloat = 34
    }
}

/// The Blog tab's web view and its state: the page keeps the app view, hands discussions to
/// the app and sends everything else to Safari.
@MainActor
final class BlogWebModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate {
    enum Phase: Equatable { case loading, ready, failed }

    /// `loading` and `failed` cover the page only until the first page showed; after that a
    /// failed load keeps what the reader sees.
    @Published private(set) var phase: Phase = .loading
    /// The page can go back and is not the start page: the iPad's back chevron (ios#371).
    @Published private(set) var showsBack = false
    private var historyObservations: [NSKeyValueObservation] = []
    let start: URL
    let webView: WKWebView
    /// A tap on "Diskussion": the article's permalink.
    var openDiscussion: ((URL) -> Void)?
    /// The comments under a single article's page (#319); BlogTab sets it. The closure it gets
    /// reports the footer's height.
    var commentsFooter: ((URL, @escaping (CGFloat) -> Void) -> AnyView?)?

    /// The comments footer on the page shown now, in the web view's scroll view under the content.
    private var footer: UIHostingController<AnyView>?
    private var footerHeight: CGFloat = 0
    /// The room for the tab bar and the mini player (setBottomBar); the footer's height comes on top.
    private var barRoom: CGFloat = 0
    private var contentSizeObservation: NSKeyValueObservation?

    /// The signed-in person, for WordPress's web login (BlogWebLogin.swift).
    struct Member {
        let userID: String
        /// The current Matrix access token.
        let token: () async -> String?
        /// Makes the SDK refresh an expired token (any authenticated call does).
        let refresh: () async -> Void
    }

    private var member: Member?
    /// Asked once per app start and person; a used or expired link may ask once more.
    private var webLoginDone: String?
    private var webLoginRunning = false
    private var webLoginRetries = 0
    private let log = Logger(subsystem: Brand.bundleID, category: "blog")

    /// `webBackSwipe`: the edge swipe goes back in the page's history. Off for a post over the
    /// search, where the swipe belongs to the navigation stack and returns to the hits (#323).
    init(start: URL, webBackSwipe: Bool = true) {
        self.start = start
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        // The blog reads top to bottom: a quote or picture wider than a phone's screen in an old
        // post let the page slide sideways and cut the text off on the left (Alex O., #bugs
        // 2026-12-05). The page itself is clipped to the screen's width. The first guard (#163)
        // pushed the scroll position back on every change and made the page jitter while
        // scrolling (Alex O., 17:15). Zooming in still pans.
        configuration.userContentController.addUserScript(BlogLayout.clipSideways)
        // The page loads before SwiftUI lays the web view out (Blog is the start tab; the signed-in
        // view replaces the signed-out one). At 0 points wide WebKit chose the smallest picture of
        // every srcset (w320) and kept it once the view had its size: the newest article's lead
        // image was blurry and blocky (Thorsten, iPad and iPhone, 2026-12-10). The screen's size
        // until then makes it choose for the screen.
        webView = WKWebView(frame: BlogLayout.startFrame(), configuration: configuration)
        super.init()
        // The page's audio and video go through the app's players (BlogMedia.swift).
        BlogMedia.install(in: webView.configuration) { [weak self] in self?.webView }
        // Cards scrolled past read their articles; unread ones get a dot (ArticleSeen, ios#414).
        ArticleSeen.install(in: webView.configuration)
        let background = UIColor(Theme.background)
        webView.isOpaque = false
        webView.backgroundColor = background
        webView.scrollView.backgroundColor = background
        webView.underPageBackgroundColor = background
        webView.allowsBackForwardNavigationGestures = webBackSwipe
        historyObservations = [
            webView.observe(\.canGoBack, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateShowsBack() }
            },
            webView.observe(\.url, options: [.new]) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.updateShowsBack() }
            },
        ]
        webView.navigationDelegate = self
        webView.uiDelegate = self
        #if DEBUG
        webView.isInspectable = true
        #endif
        let refresh = UIRefreshControl()
        refresh.addTarget(self, action: #selector(pulled(_:)), for: .valueChanged)
        webView.scrollView.refreshControl = refresh
        webView.scrollView.alwaysBounceHorizontal = false
        webView.scrollView.showsHorizontalScrollIndicator = false
        // The room under the page is the app's alone (setBottomBar): the web view keeps none of its
        // own. It kept the bar's height until a page with viewport-fit=cover (the blog's theme)
        // loaded and then none, after the app had subtracted it; "Mitdiskutieren" stayed under
        // the bar in an article opened from the search (ios#368).
        webView.scrollView.contentInsetAdjustmentBehavior = .never
        #if DEBUG && targetEnvironment(simulator)
        if TestGate.cookie() != nil {
            // Set before the first request, or the first page meets the gate (TestGate.swift).
            Task { @MainActor [weak self] in
                guard let self else { return }
                if await TestGate.install(in: configuration.websiteDataStore) { log.info("beta test gate cookie set") }
                webView.load(URLRequest(url: start))
            }
            return
        }
        #endif
        webView.load(URLRequest(url: start))
    }


    /// Room at the page's end for the tab bar (#203): what the bar covers, less what the web view
    /// already keeps clear by itself, and the mini player's room while it shows.
    func setBottomBar(_ bar: CGFloat, miniPlayer: CGFloat = 0) {
        let scrollView = webView.scrollView
        barRoom = BlogLayout.bottomRoom(bar: bar, kept: scrollView.adjustedContentInset.bottom - scrollView.contentInset.bottom)
            + miniPlayer
        applyBottomInset()
    }

    private func applyBottomInset() {
        let scrollView = webView.scrollView
        let inset = barRoom + footerHeight
        guard scrollView.contentInset.bottom != inset else { return }
        scrollView.contentInset.bottom = inset
        scrollView.verticalScrollIndicatorInsets.bottom = barRoom
    }

    // MARK: Comments footer (#319)

    /// After a page loaded: a single article gets its comments under the content.
    private func attachFooterIfArticle() async {
        guard let page = webView.url, let make = commentsFooter else { return }
        let links = (try? await webView.callAsyncJavaScript(ArticleFooter.findLinks, arguments: [:], in: nil,
                                                             contentWorld: .defaultClient)) as? [String] ?? []
        // Another page may have started loading meanwhile.
        guard webView.url == page,
              let found = ArticleFooter.article(onPage: page, discussionLinks: links, blogHost: start.host()) else { return }
        // An article's own page, however it was reached, reads it (ios#414).
        ArticleReads.current?.read(article: found.url, opened: true)
        _ = try? await webView.callAsyncJavaScript(ArticleFooter.hideLink, arguments: ["index": found.index], in: nil,
                                                   contentWorld: .defaultClient)
        guard webView.url == page, let view = make(found.url, { [weak self] height in self?.footerResized(height) }) else { return }
        removeFooter()
        let host = UIHostingController(rootView: view)
        host.safeAreaRegions = []
        host.view.backgroundColor = UIColor(Theme.background)
        let scrollView = webView.scrollView
        let width = scrollView.bounds.width
        footerHeight = host.sizeThatFits(in: CGSize(width: width, height: .greatestFiniteMagnitude)).height
        scrollView.addSubview(host.view)
        footer = host
        contentSizeObservation = scrollView.observe(\.contentSize, options: [.new]) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.layoutFooter() }
        }
        layoutFooter()
    }

    private func footerResized(_ height: CGFloat) {
        guard footer != nil, abs(height - footerHeight) > 0.5 else { return }
        footerHeight = height
        layoutFooter()
    }

    private func layoutFooter() {
        guard let footer else { return }
        let scrollView = webView.scrollView
        footer.view.frame = ArticleFooter.frame(contentHeight: scrollView.contentSize.height, width: scrollView.bounds.width,
                                                footerHeight: footerHeight)
        applyBottomInset()
    }

    private func removeFooter() {
        contentSizeObservation = nil
        footer?.view.removeFromSuperview()
        footer = nil
        footerHeight = 0
        applyBottomInset()
    }

    func retry() {
        phase = .loading
        if webView.url == nil { webView.load(URLRequest(url: start)) } else { webView.reload() }
    }

    /// A tap on the logo: the start page, or its top when already there.
    func goHome() {
        if let url = webView.url, BlogLinks.withAppView(url) == BlogLinks.withAppView(start) {
            webView.scrollView.setContentOffset(CGPoint(x: 0, y: -webView.scrollView.adjustedContentInset.top), animated: true)
        } else {
            webView.load(URLRequest(url: start))
        }
    }

    /// The iPad's back chevron: the page before in the web view's history.
    func goBack() {
        webView.goBack()
    }

    private func updateShowsBack() {
        let new = Self.showsBack(canGoBack: webView.canGoBack, page: webView.url, start: start)
        if showsBack != new { showsBack = new }
    }

    /// A back chevron only where it leads somewhere: never on the start page, whose history may
    /// hold the same page from before the web login.
    nonisolated static func showsBack(canGoBack: Bool, page: URL?, start: URL) -> Bool {
        guard canGoBack, let page else { return false }
        return BlogLinks.withAppView(page) != BlogLinks.withAppView(start)
    }

    /// An article, from "Artikel lesen".
    func open(_ article: URL) {
        let target = BlogLinks.withAppView(article)
        if let url = webView.url, DiscussionStore.key(for: url) == DiscussionStore.key(for: target) { return }
        webView.load(URLRequest(url: target))
    }

    @objc private func pulled(_ control: UIRefreshControl) {
        // Ends when the page has loaded (didFinish/didFail), not at once.
        if webView.url == nil { webView.load(URLRequest(url: start)) } else { webView.reload() }
    }

    private func finished(failed: Bool) {
        webView.scrollView.refreshControl?.endRefreshing()
        if !failed { phase = .ready } else if phase != .ready { phase = .failed }
        if !failed {
            Task { await webLoginIfNeeded() }
            Task { await attachFooterIfArticle() }
            ArticleSeen.showUnread(unreadKeys, in: webView)
            ArticleReads.current?.reload()
        }
    }

    /// The unread articles' path keys: dots on their cards, now and on every page loaded later.
    private var unreadKeys: Set<String> = []

    func showUnread(_ keys: Set<String>) {
        guard keys != unreadKeys else { return }
        unreadKeys = keys
        ArticleSeen.showUnread(keys, in: webView)
    }

    // MARK: WordPress session for members

    func setMember(_ new: Member?) {
        let before = member?.userID
        member = new
        guard new?.userID != before else { return }
        webLoginDone = nil
        webLoginRetries = 0
        if new == nil, before != nil {
            Task { await removeWordPressCookies() }
        } else if phase == .ready {
            Task { await webLoginIfNeeded() }
        }
    }

    /// POST web-login from the page (same origin, past beta's gate), then open the one-time
    /// address it returns. Only from an HTTPS blog page: never send the Matrix token over HTTP.
    private func webLoginIfNeeded() async {
        guard let member, webLoginDone != member.userID, !webLoginRunning,
              let page = webView.url, page.scheme?.lowercased() == "https",
              let host = page.host()?.lowercased(),
              BlogLinks.blogHosts.contains(host) || host == start.host()?.lowercased(),
              !page.path().hasPrefix("/chat/web-login") else { return }
        webLoginRunning = true
        defer { webLoginRunning = false }
        for attempt in 0..<2 {
            guard let token = await member.token() else { return }
            let answer: Any?
            do {
                answer = try await webView.callAsyncJavaScript(
                    WebLogin.script,
                    arguments: ["path": WebLogin.path, "token": token, "weiter": WebLogin.weiter(for: page)],
                    in: nil, contentWorld: .defaultClient)
            } catch {
                log.error("web login: \(error.localizedDescription, privacy: .public)")
                webLoginDone = member.userID
                return
            }
            let result = answer as? [String: Any]
            let status = (result?["status"] as? NSNumber)?.intValue ?? 0
            switch WebLogin.outcome(status: status, body: result?["body"] as? String ?? "", pageHost: host) {
            case .open(let url):
                webLoginDone = member.userID
                webView.load(URLRequest(url: url))
                return
            case .refreshToken where attempt == 0:
                await member.refresh()
            case .refreshToken:
                log.error("web login: token refused twice")
                webLoginDone = member.userID
                return
            case .stop(let reason):
                log.info("web login: \(reason, privacy: .public)")
                webLoginDone = member.userID
                return
            }
        }
    }

    private func removeWordPressCookies() async {
        let dataStore = webView.configuration.websiteDataStore
        let cookieStore = dataStore.httpCookieStore
        for cookie in await cookieStore.allCookies() where WordPressCookies.isWordPress(cookie) {
            await cookieStore.deleteCookie(cookie)
        }
        // Clear cached/stored web data for blog hosts without touching beta's staff-gate cookie.
        let types: Set<String> = [
            WKWebsiteDataTypeLocalStorage,
            WKWebsiteDataTypeSessionStorage,
            WKWebsiteDataTypeIndexedDBDatabases,
            WKWebsiteDataTypeDiskCache,
            WKWebsiteDataTypeMemoryCache,
        ]
        let records = await dataStore.dataRecords(ofTypes: types)
        let blogRecords = records.filter { record in
            let name = record.displayName.lowercased()
            return name == "iphoneblog.de" || name.hasSuffix(".iphoneblog.de")
        }
        if !blogRecords.isEmpty {
            await dataStore.removeData(ofTypes: types, for: blogRecords)
        }
        webView.reload()
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { return decisionHandler(.cancel) }
        // Taps are routed below. Everything else (redirects, a page's script, reloads, frames) may
        // show only the blog in the main frame; anything off it opens in Safari, so the app does
        // not count as unrestricted web access in the age rating (BlogURLPolicy).
        guard action.navigationType == .linkActivated || url.scheme == "iphoneblog-chat" else {
            switch BlogURLPolicy.decide(url, mainFrame: action.targetFrame?.isMainFrame ?? true, blogHost: start.host()) {
            case .allow: return decisionHandler(.allow)
            case .cancel: return decisionHandler(.cancel)
            case .openOutside:
                decisionHandler(.cancel)
                UIApplication.shared.open(url)
                return
            }
        }
        switch BlogLinks.classify(url, blogHost: start.host()) {
        case .discussion(let article):
            decisionHandler(.cancel)
            openDiscussion?(article)
        case .blog(let keepingAppView):
            if let keepingAppView, action.targetFrame?.isMainFrame ?? true {
                decisionHandler(.cancel)
                webView.load(URLRequest(url: keepingAppView))
            } else {
                decisionHandler(.allow)
            }
        case .external:
            decisionHandler(.cancel)
            UIApplication.shared.open(url)
        case .ignore:
            decisionHandler(url.scheme == "iphoneblog-chat" ? .cancel : .allow)
        }
    }

    /// A used or expired one-time link answers 410: stay on the page and ask for a new one, once.
    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        guard let http = response.response as? HTTPURLResponse, http.statusCode == 410,
              http.url?.path().hasPrefix("/chat/web-login") == true else { return .allow }
        if webLoginRetries < 1 {
            webLoginRetries += 1
            webLoginDone = nil
            Task { await webLoginIfNeeded() }
        }
        return .cancel
    }

    /// A new page replaces the one shown: its comments go with it.
    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        removeFooter()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finished(failed: false)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finished(failed: !Self.isCancel(error))
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finished(failed: !Self.isCancel(error))
    }

    /// iOS ends a web view's content process under memory pressure; the page would stay blank.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        webView.reload()
    }

    /// A load the app replaced itself (app=1, Diskussion) is not a failure.
    private static func isCancel(_ error: Error) -> Bool {
        let error = error as NSError
        return (error.domain == NSURLErrorDomain && error.code == NSURLErrorCancelled)
            || (error.domain == "WebKitErrorDomain" && error.code == 102) // frame load interrupted
    }

    // MARK: WKUIDelegate

    /// `target="_blank"` links: same rules, never a second web view.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url {
            switch BlogLinks.classify(url, blogHost: start.host()) {
            case .discussion(let article): openDiscussion?(article)
            case .blog(let keeping): webView.load(URLRequest(url: keeping ?? url))
            case .external: UIApplication.shared.open(url)
            case .ignore: break
            }
        }
        return nil
    }
}

/// The web view in SwiftUI; the model owns it.
struct BlogWebView: UIViewRepresentable {
    let model: BlogWebModel

    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ view: WKWebView, context: Context) { }
}

/// Where a link in the blog leads. Pure, so it is tested without a web view.
enum BlogLinks {
    enum Target: Equatable {
        /// `iphoneblog-chat://diskussion?url=<permalink>`: the article's discussion.
        case discussion(URL)
        /// A page of the blog; non-nil when app=1 must be added to keep the app view.
        case blog(keepingAppView: URL?)
        /// Anywhere else: Safari.
        case external
        /// about:blank, data: and the like, which the page loads for itself.
        case ignore
    }

    static let blogHosts: Set<String> = ["www.iphoneblog.de", "iphoneblog.de", "beta.iphoneblog.de"]

    /// A blog address on the blog the tab shows: the search knows www's addresses, the tab may
    /// show beta (or a test fixture). Other sites stay as they are.
    static func onBlog(_ url: URL, start: URL) -> URL {
        guard let host = url.host()?.lowercased(), blogHosts.contains(host),
              let startHost = start.host(), startHost.lowercased() != host,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.scheme = start.scheme
        components.host = startHost
        components.port = start.port
        return components.url ?? url
    }

    /// The same address with `app=1`, once.
    static func withAppView(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return url }
        components.queryItems = (components.queryItems ?? []).filter { $0.name != "app" } + [URLQueryItem(name: "app", value: "1")]
        return components.url ?? url
    }

    static func classify(_ url: URL, blogHost: String?) -> Target {
        switch url.scheme?.lowercased() {
        case "iphoneblog-chat":
            guard url.host() == "diskussion",
                  let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                    .queryItems?.first(where: { $0.name == "url" })?.value,
                  let article = URL(string: raw), ["http", "https"].contains(article.scheme?.lowercased() ?? ""),
                  article.host() != nil else { return .ignore }
            return .discussion(article)
        case "http", "https":
            guard let host = url.host()?.lowercased(),
                  blogHosts.contains(host) || host == blogHost?.lowercased() else { return .external }
            // Real blog hosts always upgrade http -> https so the WebView never loads cleartext blog pages.
            let needsHTTPS = blogHosts.contains(host) && url.scheme?.lowercased() == "http"
            var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
            if needsHTTPS { components?.scheme = "https" }
            let items = components?.queryItems ?? []
            let hasApp = items.contains(where: { $0.name == "app" && $0.value == "1" })
            if hasApp && !needsHTTPS { return .blog(keepingAppView: nil) }
            if !hasApp { components?.queryItems = items + [URLQueryItem(name: "app", value: "1")] }
            return .blog(keepingAppView: components?.url)
        case "mailto", "tel":
            return .external
        default:
            return .ignore
        }
    }
}

/// What the app adds to the blog's page.
enum BlogLayout {
    /// Nothing wider than the screen: the page cannot slide sideways, and a too-wide picture is
    /// cut at the screen's edge instead of pushing the text out. The real fix is the theme's.
    /// `body` only: on `html` the rule stopped the theme's `body { overflow-y: auto }` from
    /// passing to the page, so `body` became a scroll box and the article's sticky headline
    /// scrolled away (#318).
    static let css = "body { overflow-x: clip !important; max-width: 100vw; }"

    /// Clear space between the page's last link and the tab bar, so it is easy to tap (#203,
    /// phlp on build 658: clearing the bar alone sat too close to it).
    static let pageEndMargin: CGFloat = 28

    /// The extra room at the page's end so its last link clears the tab bar with a margin (#203):
    /// the bar's height (with the home indicator) and the margin, less what the scroll view keeps
    /// clear by itself.
    static func bottomRoom(bar: CGFloat, kept: CGFloat) -> CGFloat { max(0, bar + pageEndMargin - max(0, kept)) }

    /// The web view's frame before SwiftUI lays it out: the screen's, never zero, so the page's
    /// pictures are chosen for the screen's width.
    static func startFrame(screen: CGRect? = nil) -> CGRect {
        let bounds = screen
            ?? UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.screen.bounds }.first
            ?? UIScreen.main.bounds
        return bounds.width > 0 ? CGRect(origin: .zero, size: bounds.size) : CGRect(x: 0, y: 0, width: 402, height: 874)
    }

    static var clipSideways: WKUserScript {
        let source = """
        (function () {
          var style = document.createElement('style');
          style.id = 'iphoneblog-app-layout';
          style.textContent = '\(css)';
          (document.head || document.documentElement).appendChild(style);
        })();
        """
        return WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
    }
}
