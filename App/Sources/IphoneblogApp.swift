import AVFoundation
import SwiftUI

@main
struct IphoneblogApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()

    init() {
        // Darstellung (Ich) on every window, the ones that appear later too.
        AppAppearance.watchNewWindows()
        // Opening the app leaves other apps' audio playing (#276): iOS starts an app in the
        // exclusive .soloAmbient, so the first sound the app prepares would pause them.
        PickerClick.mixable(AVAudioSession.sharedInstance())
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(model)
                .tint(Theme.teal)
                // Darstellung (Ich): on the windows, not preferredColorScheme, so the UIKit
                // screens and sheets follow and Automatisch returns to the system's at once.
                .onAppear { AppAppearance.apply() }
                .task { await model.restore() }
                // Chat links on chat.iphoneblog.de (universal links) open the message in the app.
                .onOpenURL { model.open($0) }
                // The frame-rate readout and the device metrics (docs/performance.md).
                .background(PerfInstrumentsHook().frame(width: 0, height: 0))
                .onAppear { MetricsReporter.shared.start() }
        }
    }
}

struct RootView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        switch model.state {
        case .starting:
            ProgressView()
        case .signedOut, .signingIn:
            MainView(router: model.router, session: nil)
        case .signedIn(let session):
            #if TWO
            // Debug only: the media playground with -IPHONEBLOG_MEDIA_PLAYGROUND (OwnChat/Media).
            SignedInMain(router: model.router, session: session).mediaPlayground(client: session.client)
            #else
            SignedInMain(router: model.router, session: session)
            #endif
        }
    }
}

/// Watches the session and its lists so the tab badges follow them.
private struct SignedInMain: View {
    @ObservedObject var router: Router
    @ObservedObject var session: ChatSession
    @ObservedObject var rooms: RoomListModel
    @ObservedObject var mentions: MentionsModel

    init(router: Router, session: ChatSession) {
        self.router = router
        self.session = session
        rooms = session.rooms
        mentions = session.mentions
    }

    var body: some View { MainView(router: router, session: session) }
}
