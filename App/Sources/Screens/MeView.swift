import PhotosUI
import SwiftUI

/// Ich, signed in: the profile, then five rows that each open a page (variant B, Thorsten
/// 2026-12-06, MePages.swift), sign out, and the version. Every row's summary says what its page
/// holds or how it is set.
struct MeView: View {
    @EnvironmentObject private var model: AppModel
    @ObservedObject var session: ChatSession
    @ObservedObject var prefs: NotificationPrefs
    @ObservedObject var router: Router
    @ObservedObject private var push = PushCenter.shared
    @State private var confirmSignOut = false
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var avatarBusy = false
    /// TestFlight or Xcode copy (StoreKit); the start-timing line is for testers, never the App Store.
    @State private var isTestBuild = false
    /// The picked picture while the person places it (AvatarCropView).
    @State private var cropping: PickedImage?
    /// The upload's share, 0 to 1, while it runs (Alex: the web gave no feedback at all).
    @State private var uploadProgress: Double?
    /// The member's private video feed, as `/konto/` shows it (2026-12-06).
    @StateObject private var videoFeed: VideoFeedModel

    init(session: ChatSession, prefs: NotificationPrefs, router: Router) {
        self.session = session
        self.prefs = prefs
        self.router = router
        _videoFeed = StateObject(wrappedValue: VideoFeedModel(source: VideoFeedModel.source(token: { [weak session] in
            await MainActor.run { try? session?.client.session().accessToken }
        }, refresh: session.tokenRefresh)))
    }

    var body: some View {
        NavigationStack(path: $router.places.mePath) {
            overview
                .tabTitle("Ich", id: "me")
                .navigationDestination(for: Router.MePage.self) { page in
                    MePageView(page: page, session: session, prefs: prefs, router: router, videoFeed: videoFeed)
                }
        }
        .task { await push.refreshAuthorization() }
        // The #one rooms for the Mitteilungen page and its summary: only the #one tab loaded
        // them, so someone who went to Ich first saw no rooms there.
        .task(id: session.isOneMember) { await session.loadOneRooms() }
        .task(id: session.oneRooms.map(\.id)) { await prefs.load() }
        // Asked each time Ich opens: the address is the member's, and a lapsed one loses it.
        .task(id: session.isOneMember) {
            if session.isOneMember { await videoFeed.load() } else { videoFeed.clear() }
        }
    }

    private var overview: some View {
        ScrollView {
            VStack(spacing: 0) {
                profile

                SettingsGroup {
                    MePageRow(page: .notifications, detail: notificationsSummary)
                    MePageRow(page: .one, detail: MeSummary.one(hasFeed: session.isOneMember && videoFeed.feed != nil))
                    MePageRow(page: .privacy, detail: session.isOneMember ? "Blockiert, Kontaktdaten, Moderation" : "Blockiert, Moderation")
                }
                .padding(.top, 22)
                SettingsGroup {
                    AppearanceRow()
                }
                .padding(.top, 12)
                SettingsGroup {
                    MePageRow(page: .account, detail: "iphoneblog.de, Konto löschen")
                    MePageRow(page: .about, detail: "Datenschutz, Impressum, Lizenzen")
                }
                .padding(.top, 12)

                #if TWO
                // Whose conversation views open from Für dich, pushes, links, the blog and the
                // search: Element X's or our own. "one" and "two" keep theirs (ChatScreens).
                // Only with the compiler flag TWO (docs/two.md).
                GroupHeader("Foyer")
                SettingsGroup {
                    SettingsRow(label: "Chat-Ansicht") {
                        Picker("Chat-Ansicht", selection: $router.chatViews) {
                            ForEach(ChatViewChoice.allCases) { Text($0.label).tag($0) }
                        }
                        .pickerStyle(.segmented)
                        .fixedSize()
                        .accessibilityIdentifier("me.chatViews")
                    }
                }
                #endif

                SettingsGroup {
                    Button { confirmSignOut = true } label: {
                        SettingsRow(label: "Abmelden", labelColor: Theme.coralText)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("me.signOut")
                }
                .padding(.top, 28)

                Text("Version \(Bundle.main.shortVersion) (\(Bundle.main.buildNumber))")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.ink3)
                    .padding(.top, 18)
                // The last launch's timing, for testers to send (2026-11-21, docs/performance.md):
                // a tap copies build, device and every start-up step with its time.
                if isTestBuild, let summary = StartTrace.lastSummary {
                    Button {
                        UIPasteboard.general.string = StartTrace.lastReport
                        router.notice = "Ladezeit kopiert."
                    } label: {
                        Text("Ladezeit beim letzten Start: \(summary)")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.ink3)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Kopiert die Zeiten")
                    .accessibilityIdentifier("me.startTiming")
                    .padding(.top, 4)
                }
                Color.clear.frame(height: 30)
            }
        }
        .background(Theme.group)
        .task { isTestBuild = MetricsReporter.isTestBuild(await MetricsReporter.currentEnvironment()) }
        .confirmationDialog("Auf diesem Gerät abmelden?", isPresented: $confirmSignOut, titleVisibility: .visible) {
            Button("Abmelden", role: .destructive) { Task { await model.signOut() } }
        } message: {
            Text("Deine Nachrichten bleiben auf dem Server. Du meldest dich mit deinem Blog-Konto wieder an.")
        }
    }

    private var notificationsSummary: String {
        if push.authorization == .denied { return "In den iOS-Einstellungen aus" }
        guard prefs.hasLoaded else { return " " }
        let rooms = session.isOneMember ? session.oneRooms : []
        return MeSummary.notifications(newArticles: prefs.newArticles, mentions: prefs.mentions,
                                       rooms: rooms.map { ($0.name, prefs.roomModes[$0.id] ?? .mentions) })
    }

    /// The old picture stays until the new one is on the server; the progress shows meanwhile.
    private func upload(_ square: UIImage, _ jpeg: Data) {
        uploadProgress = 0
        Task {
            defer { uploadProgress = nil }
            do {
                try await session.setAvatar(jpeg: jpeg, image: square) { uploadProgress = $0 }
                router.notice = "Profilbild gespeichert."
            } catch let error as URLError where [.notConnectedToInternet, .networkConnectionLost, .timedOut].contains(error.code) {
                router.notice = "Keine Verbindung. Dein altes Profilbild bleibt."
            } catch {
                router.notice = "Das Profilbild ließ sich nicht speichern. Dein altes bleibt."
            }
        }
    }

    private var profile: some View {
        HStack(spacing: 14) {
            // The picture is the person's own (testers: "Profilbilder lassen sich nicht setzen");
            // the name stays the blog's.
            PhotosPicker(selection: $pickedPhoto, matching: .images) {
                ZStack {
                    if let avatar = session.avatar {
                        Image(uiImage: avatar).resizable().scaledToFill()
                            .frame(width: Theme.Size.profileAvatar, height: Theme.Size.profileAvatar)
                            .clipShape(AvatarShape.of(Theme.Size.profileAvatar))
                    } else {
                        InitialsAvatar(name: session.displayName ?? MentionsModel.localpart(session.userID), size: Theme.Size.profileAvatar)
                    }
                    if let uploadProgress {
                        AvatarShape.of(Theme.Size.profileAvatar).fill(.black.opacity(0.45))
                            .frame(width: Theme.Size.profileAvatar, height: Theme.Size.profileAvatar)
                        ProgressView(value: uploadProgress)
                            .progressViewStyle(.circular)
                            .tint(.white)
                            .accessibilityLabel("Profilbild wird hochgeladen")
                            .accessibilityValue("\(Int(uploadProgress * 100)) Prozent")
                            .accessibilityIdentifier("me.avatarProgress")
                    } else if avatarBusy {
                        ProgressView()
                    }
                }
            }
            .accessibilityLabel("Profilbild wählen")
            .accessibilityIdentifier("me.avatar")
            .contextMenu {
                if session.avatar != nil {
                    Button("Profilbild entfernen", role: .destructive) {
                        Task {
                            avatarBusy = true
                            try? await session.removeAvatar()
                            avatarBusy = false
                        }
                    }
                }
            }
            .onChange(of: pickedPhoto) { _, item in
                guard let item else { return }
                Task {
                    avatarBusy = true
                    defer { avatarBusy = false; pickedPhoto = nil }
                    guard let data = try? await item.loadTransferable(type: Data.self), let image = UIImage(data: data) else {
                        router.notice = "Dieses Bild lässt sich nicht öffnen. Wähl ein anderes."
                        return
                    }
                    cropping = PickedImage(image: image)
                }
            }
            .fullScreenCover(item: $cropping) { picked in
                AvatarCropView(image: picked.image, onCancel: { cropping = nil }) { square, jpeg in
                    cropping = nil
                    upload(square, jpeg)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(session.displayName ?? MentionsModel.localpart(session.userID))
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                Text(MentionsModel.shownID(session.userID))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink3)
                HStack(spacing: 12) {
                    PhotosPicker(selection: $pickedPhoto, matching: .images) { Text(session.avatar == nil ? "Bild wählen" : "Bild ändern") }
                    if session.avatar != nil {
                        Button("Bild entfernen") {
                            Task {
                                avatarBusy = true
                                try? await session.removeAvatar()
                                avatarBusy = false
                            }
                        }
                        .accessibilityIdentifier("me.avatarRemove")
                    }
                }
                .font(.system(size: 13, weight: .medium))
                .foregroundStyle(Theme.teal)
                .padding(.top, 2)
                if session.isOneMember {
                    Text("#one-Mitglied")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.coralText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 2)
                        .background(Theme.coralSoft, in: Capsule())
                        .padding(.top, 3)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Theme.cell, in: CardShape.shape)
        .padding(.horizontal, Theme.Space.page)
    }
}

/// The private video feed on Ich: subscribe in Apple Podcasts with one tap, or copy the address
/// for any other podcast app, as the blog's `/konto/` card offers (docs/chat.md in
/// iphoneblog-wordpress, "The member's video feed").
struct VideoFeedRows: View {
    let feed: VideoFeed
    @ObservedObject var router: Router

    var body: some View {
        LinkRow(label: "Video-Feed in Podcasts abonnieren", external: true) {
            UIApplication.shared.open(feed.podcastURL) { opened in
                // Without Apple's Podcasts app nothing answers `podcast://`: copy instead.
                guard !opened else { return }
                Self.copy(feed)
                router.notice = "Podcasts ist nicht installiert. Die Feed-Adresse ist kopiert."
            }
        }
        .accessibilityIdentifier("me.videoFeed.subscribe")
        Button {
            Self.copy(feed)
            router.notice = "Feed-Adresse kopiert. Sie ist nur für dich."
        } label: {
            SettingsRow(label: "Video-Feed-Adresse kopieren") {
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("me.videoFeed.copy")
    }

    static func copy(_ feed: VideoFeed) { UIPasteboard.general.string = feed.url.absoluteString }
}

/// A picked picture as a sheet item.
struct PickedImage: Identifiable {
    let id = UUID()
    let image: UIImage
}
