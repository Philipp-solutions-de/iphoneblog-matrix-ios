import IBChatKit
import Network
import SwiftUI

/// The connection as the app sees it (phlp, #bugs 2026-12-05: "Hatte gerade schlechtes Netz.
/// Können wir da was sinnvolles anzeigen, wenn die Verbindung nicht klappt"): no network at all,
/// from the system's path; or a weak one, from requests that time out or lose the connection and
/// from the chat's sync stopping with an error. One success, or a running sync, clears "weak".
@MainActor
final class ConnectionStatus: ObservableObject {
    static let shared = ConnectionStatus()

    enum State: Equatable { case good, weak, offline }

    @Published private(set) var offline = false
    @Published private(set) var weakRequests = false
    @Published private(set) var syncStruggling = false
    /// Counts each return of the network and each "Nochmal": screens and the sync load again then.
    @Published private(set) var cameBack = 0

    /// "Nochmal": everything that waits on the network tries at once.
    func retryNow() {
        weakRequests = false
        cameBack += 1
    }

    var state: State {
        #if DEBUG
        switch TestSwitches.value("IPHONEBLOG_CONNECTION") {
        case "offline": return .offline
        case "weak": return .weak
        case "switch": return isWeakForTest ? .weak : .good
        default: break
        }
        #endif
        if offline { return .offline }
        return weakRequests || syncStruggling ? .weak : .good
    }

    #if DEBUG
    /// IPHONEBLOG_CONNECTION=switch: the connection turns weak and good again while the app runs, as
    /// the UI test says with these two notifications (ConnectionPlaceUITests).
    @Published private var isWeakForTest = false

    private func listenForTest() {
        guard TestSwitches.value("IPHONEBLOG_CONNECTION") == "switch" else { return }
        let center = CFNotificationCenterGetDarwinNotifyCenter()
        CFNotificationCenterAddObserver(center, nil, { _, _, _, _, _ in
            Task { @MainActor in ConnectionStatus.shared.isWeakForTest = true }
        }, "de.iphoneblog.ui-test.connection.weak" as CFString, nil, .deliverImmediately)
        CFNotificationCenterAddObserver(center, nil, { _, _, _, _, _ in
            Task { @MainActor in ConnectionStatus.shared.isWeakForTest = false }
        }, "de.iphoneblog.ui-test.connection.good" as CFString, nil, .deliverImmediately)
    }
    #endif

    private let monitor = NWPathMonitor()

    private init() {
        #if DEBUG
        listenForTest()
        #endif
        ChatKitNetwork.isOffline.send(state == .offline)
        monitor.pathUpdateHandler = { [weak self] path in
            let isOffline = path.status != .satisfied
            Task { @MainActor in self?.setOffline(isOffline) }
        }
        monitor.start(queue: DispatchQueue(label: "connection-status"))
    }

    private func setOffline(_ isOffline: Bool) {
        guard isOffline != offline else { return }
        offline = isOffline
        ChatKitNetwork.isOffline.send(state == .offline)
        if !isOffline {
            weakRequests = false
            cameBack += 1
        }
    }

    /// A request failed: a network error makes the connection weak; others say nothing about it.
    func report(_ error: Error) {
        guard Self.isNetwork(error), !weakRequests else { return }
        weakRequests = true
    }

    /// A request went through.
    func reportSuccess() {
        if weakRequests { weakRequests = false }
    }

    /// The chat's sync stopped with an error, or runs again.
    func syncStruggles(_ struggling: Bool) {
        if struggling != syncStruggling { syncStruggling = struggling }
    }

    nonisolated static func isNetwork(_ error: Error) -> Bool {
        guard let error = error as? URLError else { return false }
        return [.notConnectedToInternet, .networkConnectionLost, .timedOut, .cannotConnectToHost,
                .cannotFindHost, .dnsLookupFailed, .internationalRoamingOff, .dataNotAllowed].contains(error.code)
    }
}

/// A pill while the connection is missing or weak: what is wrong, that the app keeps trying, and
/// "Nochmal" to try at once. Above the input field of a room or a thread, between it and the
/// messages (ChatComposerNotice, ios#610); on every other page above the tab bar.
struct ConnectionBanner: View {
    @ObservedObject private var status = ConnectionStatus.shared
    var aboveInput = false
    let retry: () -> Void

    var body: some View {
        Group { banner }
            .animation(.default, value: status.state)
    }

    @ViewBuilder private var banner: some View {
        if status.state != .good {
            HStack(spacing: 10) {
                Image(systemName: status.state == .offline ? "wifi.slash" : "wifi.exclamationmark")
                    .font(.system(size: 15, weight: .semibold))
                VStack(alignment: .leading, spacing: 1) {
                    Text(status.state == .offline ? "Keine Verbindung" : "Schwache Verbindung")
                        .font(.subheadline.weight(.semibold))
                    Text(status.state == .offline ? "Neues lädt, sobald das Netz wieder da ist."
                                                  : "Manches lädt gerade nicht. Die App versucht es weiter.")
                        .font(.caption)
                        .foregroundStyle(Theme.ink2)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 4)
                if status.state == .weak {
                    Button("Nochmal", action: retry)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(Theme.teal)
                        .accessibilityIdentifier("connection.retry")
                }
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
            .padding(.horizontal, 16)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("connection.banner")
            .padding(.top, aboveInput ? 8 : 0)
            // It comes in its place and goes at once: sliding, "Nochmal" passed over the send button and
            // took the tap meant for it, and the message stayed unsent (ios#610).
            .transition(.asymmetric(insertion: .opacity, removal: .identity))
        }
    }
}

/// Above the tab bar, unless an input field on screen has the banner above it. A video's page covers
/// that field, so over it the banner is here again.
struct ConnectionBannerOverTabs: View {
    @ObservedObject private var notice = ChatComposerNotice.shared
    @ObservedObject var router: Router

    var body: some View {
        if !notice.isInPlace || router.coversChat {
            ConnectionBanner { ConnectionStatus.shared.retryNow() }
                .padding(.bottom, 90)
                .transition(.identity) // not a moment longer than its place
        }
    }
}

/// A short notice at the bottom, clear of the banner above the tab bar.
struct ClearOfConnectionBanner: ViewModifier {
    @ObservedObject private var status = ConnectionStatus.shared
    @ObservedObject private var notice = ChatComposerNotice.shared
    @ObservedObject var router: Router

    func body(content: Content) -> some View {
        let isAboveInput = notice.isInPlace && !router.coversChat
        content.padding(.bottom, status.state == .good || isAboveInput ? 90 : 160)
    }
}

private extension Router {
    /// An episode's page lies above the tabs (VideoPageLayer).
    var coversChat: Bool { watching != nil || videoRequest != nil }
}
