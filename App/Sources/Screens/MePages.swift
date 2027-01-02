import IBChatKit
import SwiftUI

/// The pages under Ich's overview (variant B, Thorsten 2026-12-06): Mitteilungen, #one,
/// Privatsphäre, Konto, Über die App. Each holds what used to be one group on the long Ich list;
/// every row keeps its accessibility identifier.
extension Router.MePage {
    var title: String {
        switch self {
        case .notifications: return "Mitteilungen"
        case .one: return "#one"
        case .privacy: return "Privatsphäre"
        case .account: return "Konto"
        case .about: return "Über die App"
        }
    }

    /// The app's own icons: outline symbols in the line style of the tab bar and the #one room
    /// tiles (#199); #one keeps its tab's number sign.
    var symbol: String {
        switch self {
        case .notifications: return "bell"
        case .one: return "number"
        case .privacy: return "hand.raised"
        case .account: return "person"
        case .about: return "info.circle"
        }
    }

    /// The app's provider, shown under Über die App (#209): the App Store names the developer
    /// account, while the Impressum is the publication's. Address as on philipp-solutions.de.
    static let appProvider = "Anbieter der App: Thorsten Philipp, Philipp Solutions, Dr.-Paul-Weinhart-Str. 6, 83209 Prien am Chiemsee"

    /// The UI tests' handle on the overview's row.
    var identifier: String {
        switch self {
        case .notifications: return "me.page.notifications"
        case .one: return "me.page.one"
        case .privacy: return "me.page.privacy"
        case .account: return "me.page.account"
        case .about: return "me.page.about"
        }
    }
}

/// The overview's grey second lines.
enum MeSummary {
    /// What pushes, in a few words: articles, being meant and what the reader follows; then each #one room that is not on Normal ("bugs: Folgen"), more than two as a count.
    static func notifications(newArticles: Bool, mentions: Bool, followed: Bool, rooms: [(name: String, step: ChatStep)]) -> String {
        var parts: [String] = []
        if newArticles { parts.append("Artikel") }
        if mentions { parts.append("Erwähnungen") }
        if followed { parts.append("Gefolgtes") }
        let changed = rooms.filter { $0.step != .normal }
        if changed.count > 2 {
            parts.append("\(changed.count) Räume angepasst")
        } else {
            parts += changed.map { "\($0.name): \($0.step.title)" }
        }
        return parts.isEmpty ? "Aus" : parts.joined(separator: ", ")
    }

    static func one(hasFeed: Bool) -> String {
        hasFeed ? "Video-Feed, Wiedergabeverlauf" : "Wiedergabeverlauf"
    }
}

/// One row on the overview: its icon on a tile, the page's name, its summary. Every tile has the
/// same soft accent background (#199: five colours were too much).
struct MePageRow: View {
    let page: Router.MePage
    let detail: String

    var body: some View {
        NavigationLink(value: page) {
            HStack(spacing: 12) {
                Image(systemName: page.symbol)
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.teal)
                    .frame(width: 28, height: 28)
                    .background(Theme.tealSoft, in: RoundedRectangle(cornerRadius: 7))
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 1) {
                    Text(page.title).font(.system(size: 16)).foregroundStyle(Theme.ink)
                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.ink3).lineLimit(1)
                }
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier(page.identifier)
    }
}

/// One page under Ich.
struct MePageView: View {
    let page: Router.MePage
    @ObservedObject var session: ChatSession
    @ObservedObject var prefs: NotificationPrefs
    @ObservedObject var router: Router
    @ObservedObject var videoFeed: VideoFeedModel
    @ObservedObject private var push = PushCenter.shared
    @ObservedObject private var steps = ChatSteps.shared
    @State private var confirmRestore = false
    @State private var confirmClearProgress = false
    @State private var showLicenses = false
    @State private var showLog = false
    /// Captions in every video (CaptionsSetting); a CC tap in a player changes it too.
    @AppStorage(CaptionsSetting.key) private var captionsOn = false

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                switch page {
                case .notifications: notifications
                case .one: one
                case .privacy:
                    MeModerationRows(session: session).padding(.top, 12)
                    #if DIRECT_MESSAGES
                    ReceiveRequestsRows(direct: session.directMessages)
                    #endif
                    ShowActiveRows(active: session.activePeople)
                    if router.hasPersonPosts { AccountSwitchRows.personPosts(session) }
                    ReceiveContactsRows(session: session)
                    if router.hasMemberSearch { AccountSwitchRows.memberSearch(session) }
                case .account: account
                case .about: about
                }
                // PROBE
                if let n = Int(ProcessInfo.processInfo.environment["IPHONEBLOG_EDGE_ROWS"] ?? ""), n > 0 {
                    SettingsGroup { ForEach(0..<n, id: \.self) { SettingsRow(label: "Weiterer Raum \($0 + 1)") } }.padding(.top, 12)
                }
                Color.clear.frame(height: 30)
            }
        }
        .modifier(EdgeProbe())
        .background(Theme.group)
        .navigationTitle(page.title)
        // A small centred title, as every subpage has; the tab's own title is the large one (#200).
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: Mitteilungen

    @ViewBuilder private var notifications: some View {
        SettingsGroup {
            // Its rule names the Blog room, which a first sign-in may not know yet (ios#578).
            SettingsRow(label: "Neue Artikel", detail: session.isBlogUnknown ? "Geht, sobald der Server antwortet."
                            : "Wenn iPhoneBlog einen Artikel veröffentlicht") {
                Toggle("Neue Artikel", isOn: Binding(get: { prefs.newArticles }, set: prefs.setNewArticles)).labelsHidden()
                    .disabled(session.blogRoomID == nil)
            }
            // A reply names whom it answers, so it arrives as a mention: one rule, one switch
            // (Alex O., 2026-12-04: two rows moved together).
            SettingsRow(label: "Erwähnungen und Antworten", detail: "Wenn dich jemand @erwähnt oder dir antwortet") {
                Toggle("Erwähnungen und Antworten", isOn: Binding(get: { prefs.mentions }, set: prefs.setMentions)).labelsHidden()
            }
            .accessibilityIdentifier("me.mentions")
            // Off, the phone rings only when someone means the reader; the app looks the same.
            SettingsRow(label: "Gefolgtes melden", detail: "Räume und Threads auf Folgen, auf diesem Gerät") {
                Toggle("Gefolgtes melden", isOn: Binding(get: { steps.settings?.reportsFollowed ?? true },
                                                      set: { steps.actions?.setReportsFollowed($0) }))
                    .labelsHidden()
                    .disabled(steps.settings == nil)
            }
            .accessibilityIdentifier("me.followed")
        }
        .tint(Theme.tealBright)
        .disabled(!prefs.hasLoaded)
        .padding(.top, 12)

        // One row per #one room, Normal unless the reader chose otherwise (ChatSteps).
        if session.isOneMember, !session.oneRooms.isEmpty {
            GroupHeader("#one-Räume")
            SettingsGroup {
                ForEach(session.oneRooms) { room in
                    SettingsRow(label: room.name) {
                        Menu {
                            ChatStepPicker(step: steps.room(room.id)) { steps.choose($0, roomID: room.id) }
                        } label: {
                            HStack(spacing: 4) {
                                Text((steps.room(room.id) ?? .normal).title)
                                Image(systemName: "chevron.up.chevron.down").font(.footnote)
                            }
                            .font(.callout)
                            .foregroundStyle(Theme.ink3)
                        }
                        .accessibilityIdentifier("me.roomStep.\(room.name)")
                    }
                }
            }
            .disabled(steps.settings == nil)
            footnote("Stumm: kein Punkt, keine Mitteilung, und die Threads des Raums stehen nicht unter Threads. Normal: ein roter Punkt, das Telefon bleibt still. Folgen: eine Zahl und eine Mitteilung, bis du nachsiehst.")
        }

        if let restore = steps.actions?.restoreEarlier {
            SettingsGroup {
                Button { confirmRestore = true } label: {
                    SettingsRow(label: "Frühere Einstellungen wiederherstellen", detail: "Wie deine Räume vor Stumm, Normal und Folgen eingestellt waren") { EmptyView() }
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("me.restoreSteps")
            }
            .padding(.top, 12)
            .confirmationDialog("Frühere Einstellungen wiederherstellen?", isPresented: $confirmRestore, titleVisibility: .visible) {
                Button("Wiederherstellen") { restore() }
            } message: {
                Text("Deine Räume bekommen die Mitteilungen von früher zurück. Was du für Threads gewählt hast und was gelesen ist, bleibt.")
            }
        }

        if push.authorization == .denied {
            Button("Mitteilungen sind in den Einstellungen aus. Dort erlauben") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .font(Theme.Font.footnote)
            .foregroundStyle(Theme.teal)
            .padding(.horizontal, Theme.Space.page + 14)
            .padding(.top, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: #one

    @ViewBuilder private var one: some View {
        if session.isOneMember, let feed = videoFeed.feed {
            GroupHeader("Video-Feed")
            SettingsGroup { VideoFeedRows(feed: feed, router: router) }
            footnote("Die Adresse gehört nur dir. Gib sie nicht weiter.")
        }
        // Where each #one episode stopped, kept for the account (ADR-0001 §8).
        GroupHeader("Wiedergabe")
        SettingsGroup {
            SettingsRow(label: "Untertitel") {
                Toggle("", isOn: Binding(get: { captionsOn }, set: { CaptionsSetting.isOn = $0 }))
                    .labelsHidden()
                    .accessibilityIdentifier("me.captions")
            }
            .tint(Theme.coral)
            Button { confirmClearProgress = true } label: {
                SettingsRow(label: "Wiedergabeverlauf löschen", labelColor: Theme.coralText)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("me.clearProgress")
        }
        footnote("Alle Videos und Podcasts in #one starten wieder von vorn, auf allen Geräten.")
            .confirmationDialog("Wiedergabeverlauf löschen?", isPresented: $confirmClearProgress, titleVisibility: .visible) {
                Button("Löschen", role: .destructive) {
                    Task {
                        let confirmed = await ProgressSync.shared.deleteAll()
                        router.notice = confirmed ? "Wiedergabeverlauf gelöscht."
                            : "Auf diesem Gerät gelöscht. Auf dem Server, sobald er erreichbar ist."
                    }
                }
            } message: {
                Text("Alle Videos und Podcasts in #one starten wieder von vorn, auf allen Geräten.")
            }
    }

    // MARK: Konto

    @ViewBuilder private var account: some View {
        SettingsGroup {
            NameChangeRow()
            LinkRow(label: "Konto auf iphoneblog.de", external: true) {
                Task { if let url = await session.accountURL() { router.presentedURL = url } }
            }
            .accessibilityIdentifier("me.account")
            MeDeleteAccountRow(router: router)
        }
        .padding(.top, 12)
    }

    // MARK: Über die App

    @ViewBuilder private var about: some View {
        SettingsGroup {
            // What members agree to with their first post (App Review 1.2, ios#292).
            LinkRow(label: "Regeln für #one") {
                router.presentedURL = LegalPage.rules.url
            }
            .accessibilityIdentifier("me.rules")
            LinkRow(label: "Datenschutz") {
                router.presentedURL = LegalPage.privacy.url
            }
            .accessibilityIdentifier("me.privacy")
            // As LegalLinks has it for those signed out (Thorsten, 2026-12-04).
            LinkRow(label: "Impressum") {
                router.presentedURL = LegalPage.imprint.url
            }
            .accessibilityIdentifier("me.imprint")
            LinkRow(label: "Lizenzen") { showLicenses = true }
                .accessibilityIdentifier("me.licenses")
            LinkRow(label: "Protokoll teilen") { showLog = true }
                .accessibilityIdentifier("me.log")
        }
        .padding(.top, 12)
        .sheet(isPresented: $showLog) {
            NavigationStack {
                DisplayLogView()
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Fertig") { showLog = false } } }
            }
        }
        .sheet(isPresented: $showLicenses) {
            NavigationStack {
                LicensesView()
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { showLicenses = false } } }
            }
        }
        // Who provides the app itself; the Impressum above is the publication's (#209). The
        // address is the one on the App Store's trader information.
        Text(Router.MePage.appProvider)
            .font(.system(size: 13))
            .foregroundStyle(Theme.ink2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, Theme.Space.page + 14)
            .padding(.top, 18)
            .accessibilityIdentifier("me.provider")
        Text("Version \(Bundle.main.shortVersion) (\(Bundle.main.buildNumber))")
            .font(.system(size: 12))
            .foregroundStyle(Theme.ink3)
            .padding(.top, 18)
    }

    private func footnote(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 13))
            .foregroundStyle(Theme.ink3)
            .padding(.horizontal, Theme.Space.page + 14)
            .padding(.top, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// PROBE, never committed.
private struct EdgeProbe: ViewModifier {
    @State private var offset = ""
    private let kind = ProcessInfo.processInfo.environment["IPHONEBLOG_EDGE_PROBE"] ?? ""
    func body(content: Content) -> some View {
        styled(content)
            .onScrollGeometryChange(for: String.self) { g in
                String(format: "offset %.1f inset %.1f content %.0f box %.0f", g.contentOffset.y, g.contentInsets.top, g.contentSize.height, g.containerSize.height)
            } action: { _, new in offset = new }
            .overlay(alignment: .bottom) { Text(kind + " " + offset).font(.system(size: 11)).padding(4).accessibilityIdentifier("probe") }
    }
    @ViewBuilder private func styled(_ content: Content) -> some View {
        if #available(iOS 26.0, *) {
            switch kind {
            case "hard": content.scrollEdgeEffectStyle(.hard, for: .top)
            case "soft": content.scrollEdgeEffectStyle(.soft, for: .top)
            case "hidden": content.scrollEdgeEffectHidden(true, for: .top)
            case "margin": content.contentMargins(.top, 12, for: .scrollContent)
            default: content
            }
        } else { content }
    }
}
