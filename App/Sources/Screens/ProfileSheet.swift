import SwiftUI

/// A person in the chat: name and picture, and "Kontaktdaten teilen…" (Thorsten,
/// 2026-11-17; these words since hub#245).
/// Opened by a tap on a name, an avatar or a mention; a long press opens the sharing at once.
struct ProfileSheet: View {
    let person: Router.Person
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    @Environment(\.dismiss) private var dismiss
    @State private var name: String?
    @State private var path: [String]
    @State private var detent: PresentationDetent
    /// The profile alone: half the height, and with "Beiträge" as much as one more button needs.
    private var small: PresentationDetent { Self.small(router) }
    private static func small(_ router: Router) -> PresentationDetent { router.hasPersonPosts ? .fraction(0.65) : .medium }

    init(person: Router.Person, session: ChatSession, router: Router) {
        self.person = person
        self.session = session
        self.router = router
        // Known before the server says it once more: a blocked person's list must not show for a moment.
        _blocked = State(initialValue: session.blocked.ids.contains(person.userID))
        _path = State(initialValue: person.asksNow ? ["request"] : [])
        _detent = State(initialValue: person.asksNow ? .large : Self.small(router))
    }

    private var displayName: String { DeletedAccounts.shownName(person.userID, given: name) }
    /// Another person, not oneself and not the room bot: block and report.
    private var isOther: Bool { ContactShare.canShare(with: person.userID, me: session.userID) }
    @State private var blocked: Bool
    @State private var confirmBlock = false
    @State private var reporting = false
    private var moderation: SessionModeration { SessionModeration(session: session) }
    /// Members only, and only with another person (not oneself, not the room bot, not an author
    /// imported from Slack, who would never get it: hub#51).
    private var canShare: Bool {
        router.isMember && ContactShare.canShare(with: person.userID, me: session.userID)
            && !ImportedAuthor.isImported(person.userID)
    }

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 14) {
                MemberAvatar(userID: person.userID, name: displayName, size: 84)
                    .activeDot(person.userID, size: 84, on: Theme.background)
                    .padding(.top, 24)
                Text(displayName)
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(Theme.ink)
                Text(MentionsModel.shownID(person.userID))
                    .font(.footnote)
                    .foregroundStyle(Theme.ink3)
                ActiveLine(userID: person.userID, active: session.activePeople)
                #if DIRECT_MESSAGES
                if session.isPersonToWriteTo(person.userID) {
                    DirectMessageButton(userID: person.userID, name: displayName, direct: session.directMessages) {
                        path = ["request"]
                    } open: { route in
                        dismiss()
                        router.openDirect(route)
                    }
                }
                #endif
                if PersonPosts.isShown(for: person.userID, offered: router.hasPersonPosts, blocked: blocked) {
                    Button {
                        path = ["posts"]
                    } label: {
                        Label("Beiträge", systemImage: "text.bubble").frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                    .tint(Theme.teal)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, 10)
                    .accessibilityIdentifier("profile.posts")
                }
                if canShare {
                    Button {
                        path = ["share"]
                    } label: {
                        Label("Kontaktdaten teilen…", systemImage: "person.crop.circle.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .tint(Theme.teal)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, 10)
                    .accessibilityIdentifier("profile.shareContact")
                }
                if isOther {
                    HStack(spacing: 12) {
                        Button(blocked ? "Blockierung aufheben" : "Blockieren", role: blocked ? nil : .destructive) {
                            if blocked { Task { await setBlocked(false) } } else { confirmBlock = true }
                        }
                        .accessibilityIdentifier("profile.block")
                        Button("Melden", role: .destructive) { reporting = true }
                            .accessibilityIdentifier("profile.report")
                    }
                    .buttonStyle(.bordered)
                    .padding(.top, 6)
                }
                Spacer()
            }
            .frame(maxWidth: .infinity)
            .background(Theme.background)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Fertig") { dismiss() }
                }
            }
            .navigationDestination(for: String.self) { page in
                switch page {
                case "posts": posts
                #if DIRECT_MESSAGES
                case "request":
                    RequestSheet(userID: person.userID, name: displayName, direct: session.directMessages) {
                        if person.asksNow { dismiss() } else { path = [] }
                    } done: {
                        dismiss()
                        router.notice = "Anfrage an \(displayName) gesendet."
                    }
                #endif
                default: contacts
                }
            }
        }
        // The sharing form and the list need the whole height.
        .presentationDetents([small, .large], selection: $detent)
        .onChange(of: path) { _, path in if !path.isEmpty { detent = .large } }
        // The server's word can come while the profile is open.
        .onChange(of: small) { before, now in if detent == before { detent = now } }
        .presentationDragIndicator(.visible)
        .alert("\(displayName) blockieren?", isPresented: $confirmBlock) {
            Button("Abbrechen", role: .cancel) { }
            Button("Blockieren", role: .destructive) { Task { await setBlocked(true) } }
        } message: {
            Text("Du siehst keine Nachrichten von \(displayName) mehr. \(displayName) erfährt davon nichts. "
                 + "Unter dem Profil hebst du es wieder auf.")
        }
        .sheet(isPresented: $reporting) {
            ReportSheet(subject: .user(userID: person.userID, name: displayName), backend: moderation) {
                router.notice = $0
            }
        }
        .task {
            if isOther { blocked = (try? await moderation.ignoredUsers())?.contains(person.userID) ?? blocked }
            if person.shareNow, canShare { path = ["share"] }
            name = try? await session.client.getProfile(userId: person.userID).displayName
        }
    }

    private var posts: some View {
        PersonPostsView(person: person.userID, name: displayName, session: session) { hit in
            dismiss()
            router.openSearchHit(hit)
        }
    }

    private var contacts: some View {
        ContactShareView(recipientID: person.userID, recipientName: displayName, session: session) {
            dismiss()
            router.notice = "Kontaktdaten mit \(displayName) geteilt."
        }
    }

    private func setBlocked(_ on: Bool) async {
        do {
            if on { try await moderation.ignore(userID: person.userID) } else { try await moderation.unignore(userID: person.userID) }
            blocked = on
            router.notice = on ? "\(displayName) ist blockiert." : "Blockierung von \(displayName) aufgehoben."
        } catch {
            router.notice = "Das hat nicht geklappt. Versuch es noch einmal."
        }
    }
}

/// Choose what to share, see who gets it and a warning, then confirm once more by name. The
/// server mails the recipient; nothing appears in the chat. The number and the other address of
/// the last share are filled in (hub#163); the switches always start off.
struct ContactShareView: View {
    let recipientID: String
    let recipientName: String
    @ObservedObject var session: ChatSession
    let done: () -> Void

    @State private var offer: ContactShare.Offer?
    @State private var loadError: String?
    @State private var shareEmail = false
    /// Another address than the account's, offered only where the server takes one.
    @State private var otherChosen = false
    @State private var otherEmail = ""
    @FocusState private var otherFocused: Bool
    @State private var sharePhone = false
    @State private var phone = ""
    @State private var note = ""
    @State private var confirming = false
    @State private var sending = false
    @State private var sendError: String?

    private var chosen: [ContactShare.Field] {
        (shareEmail ? [.email] : []) + (sharePhone ? [.phone] : [])
    }

    private var usesOther: Bool { ContactShare.usesOther(otherChosen, offer: offer) }

    private var canSend: Bool { !chosen.isEmpty && missing == nil && !sending }

    /// Why the button is greyed out, where the person can fix it.
    private var missing: String? { ContactShare.missing(offer: offer, fields: chosen, phone: phone, other: usesOther ? otherEmail : nil) }

    private var request: ContactShare.Request {
        ContactShare.request(to: recipientID, fields: chosen, phone: phone, note: note,
                             other: usesOther ? otherEmail : nil, offer: offer)
    }

    var body: some View {
        Form {
            Section {
                LabeledContent("An", value: recipientName)
                    .accessibilityIdentifier("contactShare.recipient")
            } footer: {
                Text("\(recipientName) bekommt eine E-Mail mit dem, was du hier auswählst. Im Chat erscheint nichts.")
            }
            if let offer, offer.member {
                Section {
                    if offer.hasOwnEmail || offer.customEmail {
                        Toggle(isOn: $shareEmail) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text("E-Mail-Adresse")
                                if usesOther {
                                    if !offer.hasOwnEmail {
                                        Text("In deinem Konto ist keine E-Mail-Adresse hinterlegt.")
                                            .font(.footnote).foregroundStyle(Theme.ink3)
                                    }
                                } else if let email = offer.email {
                                    Text(email).font(.footnote).foregroundStyle(Theme.ink3)
                                }
                            }
                        }
                        .accessibilityIdentifier("contactShare.email")
                        if usesOther {
                            TextField("name@example.de", text: $otherEmail)
                                .keyboardType(.emailAddress)
                                .textContentType(.emailAddress)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .focused($otherFocused)
                                .accessibilityLabel("Andere E-Mail-Adresse")
                                .accessibilityIdentifier("contactShare.otherEmail")
                        }
                        if offer.customEmail, offer.hasOwnEmail {
                            Button(otherChosen ? "Adresse aus dem Konto" : "Andere Adresse") {
                                otherChosen.toggle()
                                // The field exists only after this update.
                                if otherChosen { Task { otherFocused = true } }
                            }
                            .accessibilityIdentifier("contactShare.switchEmail")
                        }
                    }
                    if offer.fields.contains(.phone) {
                        Toggle("Telefonnummer", isOn: $sharePhone)
                            .accessibilityIdentifier("contactShare.phone")
                        if sharePhone {
                            TextField("+49 170 1234567", text: $phone)
                                .keyboardType(.phonePad)
                                .textContentType(.telephoneNumber)
                                .accessibilityLabel("Telefonnummer")
                                .accessibilityIdentifier("contactShare.phoneNumber")
                        }
                    }
                } header: {
                    Text("Was du teilst")
                } footer: {
                    Text("\(offer.customEmail ? "Nummer und Adresse" : "Die Nummer") merkt sich nur \(Self.thisDevice).")
                }
                .tint(Theme.teal)
                Section("Nachricht (freiwillig)") {
                    TextField("Ein paar Worte dazu", text: $note, axis: .vertical)
                        .lineLimit(2...4)
                        .onChange(of: note) { _, text in if text.count > 500 { note = String(text.prefix(500)) } }
                        .accessibilityIdentifier("contactShare.note")
                }
            } else if offer != nil {
                Section { Text(ContactShare.Failure.notMember.message).foregroundStyle(Theme.ink2) }
            } else if let loadError {
                Section { Text(loadError).foregroundStyle(Theme.ink2) }
            } else {
                Section { ProgressView() }
            }
            Section {
                Label {
                    Text("Nur \(recipientName) bekommt diese Daten. Teile sie nur mit Menschen, denen du "
                         + "vertraust: zurückholen kannst du sie nicht.")
                } icon: {
                    Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
                .font(.subheadline)
                .foregroundStyle(Theme.ink2)
            }
            if let sendError {
                Section { Text(sendError).foregroundStyle(.red).accessibilityIdentifier("contactShare.error") }
            }
            Section {
                Button {
                    confirming = true
                } label: {
                    HStack {
                        Text("Mit \(recipientName) teilen")
                        if sending { Spacer(); ProgressView() }
                    }
                }
                .disabled(!canSend)
                .accessibilityHint(missing ?? "")
                .accessibilityIdentifier("contactShare.send")
            } footer: {
                if let missing {
                    Text(missing).foregroundStyle(Theme.ink2).accessibilityIdentifier("contactShare.missing")
                }
            }
        }
        .navigationTitle("Kontaktdaten teilen")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Kontaktdaten mit \(recipientName) teilen?", isPresented: $confirming) {
            Button("Abbrechen", role: .cancel) { }
            Button("Teilen") { Task { await send() } }
        } message: {
            Text(ContactShare.confirmation(request, offer: offer, name: recipientName))
        }
        .task { await load() }
    }

    private static var thisDevice: String {
        if ProcessInfo.processInfo.isiOSAppOnMac { return "dieser Mac" }
        return UIDevice.current.userInterfaceIdiom == .pad ? "dieses iPad" : "dieses iPhone"
    }

    private func load() async {
        guard offer == nil else { return } // shown again: what is typed stays
        do {
            let offer = try await ContactShare(session: session).offer()
            let last = RememberedContacts().load(for: session.userID)
            phone = last.phone ?? ""
            if offer.customEmail, let email = last.email {
                otherEmail = email
                otherChosen = true
            }
            self.offer = offer
        } catch {
            loadError = "Was du teilen kannst, ließ sich nicht laden. Versuch es später noch einmal."
        }
    }

    private func send() async {
        sending = true
        sendError = nil
        defer { sending = false }
        let request = request
        do {
            try await ContactShare(session: session).send(request)
            // Not after a sign-out in the meantime, which has just deleted it.
            if SessionStore().load()?.userID == session.userID {
                RememberedContacts().remember(request, offer: offer, for: session.userID)
            }
            done()
        } catch let failure as ContactShare.Failure {
            sendError = failure.message
        } catch {
            sendError = ContactShare.Failure.other.message
        }
    }
}
