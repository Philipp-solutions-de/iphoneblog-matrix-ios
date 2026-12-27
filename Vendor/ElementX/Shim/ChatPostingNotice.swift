//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Before someone's very first post, once: who will see it (Thorsten's privacy decision,
// 2026-11-16). The acknowledgement lives in the account's data (de.iphoneblog.posting_notice),
// so other devices and the web app, which uses the same key, do not ask again. Every send in
// TimelineProxy (patch) waits for `ensureAcknowledged()`; "Abbrechen" sends nothing.

import MatrixRustSDK
import OSLog
import SwiftUI
import UIKit

@MainActor
public final class ChatPostingNotice {
    public static let shared = ChatPostingNotice()

    static let eventType = "de.iphoneblog.posting_notice"
    /// The app's privacy page, set by the app (Brand.oauthPolicyURI).
    public var privacyURL: URL?
    var client: Client?
    private(set) var acknowledged = false
    private var waiting: [CheckedContinuation<Bool, Never>] = []
    private let log = Logger(subsystem: "de.iphoneblog.chatkit", category: "posting-notice")

    /// Clears cached per-account state on sign-out or session loss.
    public func reset() {
        client = nil
        acknowledged = false
    }

    /// True once the person has read the notice, now or on any device before; false if they
    /// cancelled. Shows the notice at most once at a time. A conversation of two is not #one: who
    /// reads along there stands in its own first line (ChatConversations), and the notice still
    /// comes before the first post in #one.
    func ensureAcknowledged(in roomID: String?) async -> Bool {
        if let roomID, ChatConversations.contains(roomID) { return true }
        if acknowledged { return true }
        if await hasAcknowledged() {
            acknowledged = true
            return true
        }
        log.info("posting notice: not yet acknowledged, asking")
        return await withCheckedContinuation { continuation in
            waiting.append(continuation)
            if waiting.count == 1 { present() }
        }
    }

    /// The account data, looked up in the SDK for at most 3 s (it may wait for a sync). When the
    /// SDK has no answer, too slow or no value yet, the server decides: a busy app asked a member
    /// who had read the notice long ago once more (CI, 2026-12-19: the notice over a photo being
    /// sent). Only the server's "no such data" (404), or no answer at all, shows the notice.
    private func hasAcknowledged() async -> Bool {
        guard let client else { return false }
        let local = await withTaskGroup(of: Bool?.self) { group in
            group.addTask { (try? await client.accountData(eventType: Self.eventType)).flatMap { $0 } != nil ? true : nil }
            group.addTask { try? await Task.sleep(for: .seconds(3)); return nil }
            let first = await group.next() ?? nil
            group.cancelAll()
            return first
        }
        if local == true { return true }
        return await Self.serverHasAcknowledged(client: client)
    }

    /// GET /user/{me}/account_data/de.iphoneblog.posting_notice: 200 is read, anything else not.
    private static func serverHasAcknowledged(client: Client) async -> Bool {
        guard let session = try? client.session(),
              let request = MatrixREST.request(homeserver: client.homeserver(),
                                               path: "/_matrix/client/v3/user/\(MatrixREST.segment(session.userId))/account_data/\(MatrixREST.segment(eventType))",
                                               token: session.accessToken, timeout: 10),
              let answer = try? await MatrixREST.send(request) else { return false }
        return answer.ok
    }

    private func present() {
        let view = PostingNoticeView(privacyURL: privacyURL) { [weak self] ok in self?.answer(ok) }
        let controller = UIHostingController(rootView: view.environment(\.openURL, ChatKitLinks.openURLAction))
        controller.modalPresentationStyle = .pageSheet
        controller.sheetPresentationController?.detents = [.medium()]
        controller.isModalInPresentation = true
        guard let top = Self.topViewController() else {
            log.error("posting notice: no screen to show it on")
            answer(true)
            return
        }
        log.info("posting notice: shown over \(String(describing: type(of: top)), privacy: .public)")
        top.present(controller, animated: true)
    }

    private func answer(_ ok: Bool) {
        Self.topViewController()?.dismiss(animated: true)
        if ok {
            acknowledged = true
            if let client {
                Task { try? await client.setAccountData(eventType: Self.eventType, content: #"{"acknowledged":true}"#) }
            }
        }
        let continuations = waiting
        waiting = []
        continuations.forEach { $0.resume(returning: ok) }
    }

    private static func topViewController() -> UIViewController? {
        let window = UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .first
        var top = window?.rootViewController
        while let presented = top?.presentedViewController { top = presented }
        return top
    }
}

struct PostingNoticeView: View {
    let privacyURL: URL?
    let answer: (Bool) -> Void
    @Environment(\.openURL) private var openURL

    private var style: ChatKitStyle { ChatKitStyle.current }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Bevor du schreibst")
                .font(.system(size: 22, weight: .semibold))
                .foregroundStyle(style.colors.ink)
            Text("Deine Beiträge sind für #one-Mitglieder sichtbar, Kommentare unter Artikeln auch öffentlich auf iphoneblog.de.")
                .font(.system(size: 17))
                .foregroundStyle(style.colors.ink2)
                .fixedSize(horizontal: false, vertical: true)
            if let privacyURL {
                Button("Details in der Datenschutzerklärung") { openURL(privacyURL) }
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(style.colors.accent)
            }
            Spacer(minLength: 8)
            Button { answer(true) } label: {
                Text("Verstanden").font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 48)
            }
            .buttonStyle(.borderedProminent)
            .tint(style.colors.accent)
            .accessibilityIdentifier("posting-notice.ok")
            Button("Abbrechen") { answer(false) }
                .frame(maxWidth: .infinity)
                .foregroundStyle(style.colors.ink3)
        }
        .padding(24)
    }
}
