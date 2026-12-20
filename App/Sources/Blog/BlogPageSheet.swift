import SwiftUI
import UIKit
import WebKit

/// A page of the blog opened as a sheet (the rules, Datenschutz, Impressum, a blog link in the
/// chat), in a web view the app steers, not in Safari's: SFSafariViewController lets a reader
/// follow any link, and a signed-out `/konto/` lands on the sign-in page with "Mitglied werden"
/// and the prices (App Review 3.1.3(f)). Here every link follows the Blog tab's rules
/// (`BlogLinks.classify`, `BlogURLPolicy`): the blog stays in its app view, a way to buy opens
/// nothing, anything else opens in Safari.
struct BlogPageSheet: View {
    let url: URL
    @Environment(\.dismiss) private var dismiss

    /// Which sheet shows `url`: this one for the blog's own pages, Safari's for the rest.
    static func shows(_ url: URL) -> Bool {
        guard ["http", "https"].contains(url.scheme?.lowercased() ?? ""),
              let host = url.host()?.lowercased() else { return false }
        return BlogLinks.blogHosts.contains(host) || host == BlogTab.startURL.host()?.lowercased()
    }

    var body: some View {
        NavigationStack {
            BlogPageWebView(url: BlogLinks.withAppView(url), blogHost: BlogTab.startURL.host())
                .ignoresSafeArea(edges: .bottom)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { dismiss() } } }
        }
    }
}

private struct BlogPageWebView: UIViewRepresentable {
    let url: URL
    let blogHost: String?

    func makeCoordinator() -> Coordinator { Coordinator(blogHost: blogHost) }

    func makeUIView(context: Context) -> WKWebView {
        // The default data store, so a member signed in in the Blog tab is signed in here too.
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        view.uiDelegate = context.coordinator
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) { }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate {
        let blogHost: String?

        init(blogHost: String?) { self.blogHost = blogHost }

        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                     decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            guard let url = action.request.url else { return decisionHandler(.cancel) }
            guard action.navigationType == .linkActivated else {
                switch BlogURLPolicy.decide(url, mainFrame: action.targetFrame?.isMainFrame ?? true, blogHost: blogHost) {
                case .allow: decisionHandler(.allow)
                case .cancel: decisionHandler(.cancel)
                case .openOutside:
                    decisionHandler(.cancel)
                    UIApplication.shared.open(url)
                }
                return
            }
            follow(url, in: webView, decisionHandler: decisionHandler)
        }

        /// `target="_blank"`: the same rules, never a second web view.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if let url = action.request.url { follow(url, in: webView) { _ in } }
            return nil
        }

        private func follow(_ url: URL, in webView: WKWebView,
                            decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void) {
            switch BlogLinks.classify(url, blogHost: blogHost) {
            case .blog(let keepingAppView):
                if let keepingAppView {
                    decisionHandler(.cancel)
                    webView.load(URLRequest(url: keepingAppView))
                } else {
                    decisionHandler(.allow)
                }
            case .external:
                decisionHandler(.cancel)
                UIApplication.shared.open(url)
            case .discussion, .ignore, .blocked:
                decisionHandler(.cancel)
            }
        }
    }
}
