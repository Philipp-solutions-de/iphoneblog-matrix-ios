#if BETA_APP
import SafariServices
#endif
import SwiftUI
import UIKit
import WebKit

/// The share sheet: what goes out on top, a line to write something, the #one rooms to pick
/// from, and "Senden". Everything here is #one, so the tint is the #one red (Theme.brandRed:
/// #DA505A light, #EB686E dark; ios#464).
struct ShareView: View {
    @ObservedObject var model: ShareModel
    /// The rules page, from the card above the form.
    @State private var rulesOpen = false

    static let tint = Color(UIColor { $0.userInterfaceStyle == .dark
        ? UIColor(red: 0xEB / 255, green: 0x68 / 255, blue: 0x6E / 255, alpha: 1)
        : UIColor(red: 0xDA / 255, green: 0x50 / 255, blue: 0x5A / 255, alpha: 1) })

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Teilen in #one")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("Abbrechen") { model.cancel() }
                            .accessibilityIdentifier("share.cancel")
                    }
                    if model.state == .ready || model.state == .sending {
                        ToolbarItem(placement: .confirmationAction) {
                            if model.state == .sending {
                                ProgressView()
                            } else {
                                Button("Senden") { Task { await model.send() } }
                                    .bold()
                                    .disabled(!model.canSend)
                                    .accessibilityIdentifier("share.send")
                            }
                        }
                    }
                }
        }
        .tint(Self.tint)
        .alert("Nicht gesendet", isPresented: Binding(get: { model.failure != nil }, set: { if !$0 { model.failure = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(model.failure ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        switch model.state {
        case .loading:
            ProgressView()
        case .signedOut:
            ContentUnavailableView("Nicht angemeldet", systemImage: "person.crop.circle",
                                   description: Text("Melde dich in der \(Brand.appName)-App an, dann kannst du in #one teilen."))
        case .noRooms:
            ContentUnavailableView("Kein #one-Raum", systemImage: "number",
                                   description: Text("Teilen geht in die Räume von #one. Öffne die \(Brand.appName)-App einmal, dann stehen sie hier."))
        case .ready, .sending:
            form
        }
    }

    private var form: some View {
        Form {
            // The rules before the first post, as the app shows them on the first visit to #one
            // (ios#491): sending agrees to them, so the card says so before "Senden".
            if !model.rulesSeen {
                Section {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(RulesAgreement.title).font(.headline)
                        Text(RulesAgreement.text).font(.footnote).foregroundStyle(.secondary)
                    }
                    .accessibilityElement(children: .combine)
                    Button("Regeln lesen") { rulesOpen = true }
                        .accessibilityIdentifier("share.rules.read")
                }
                .accessibilityIdentifier("share.rules")
            }
            if !model.images.isEmpty {
                Section {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(model.images) { image in
                                Image(uiImage: image.preview)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 76, height: 76)
                                    .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                                    .accessibilityLabel("Bild")
                            }
                        }
                    }
                } footer: {
                    if model.skipped > 0 {
                        Text(model.skipped == 1 ? "Ein Bild lässt sich nicht lesen und bleibt weg." : "\(model.skipped) Bilder lassen sich nicht lesen und bleiben weg.")
                    }
                }
            }
            if let link = model.link {
                Section {
                    VStack(alignment: .leading, spacing: 2) {
                        if let title = model.linkTitle {
                            Text(title).font(.body.weight(.semibold)).lineLimit(2)
                        }
                        Label(link.host() ?? link.absoluteString, systemImage: "link")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityIdentifier("share.link")
                }
            }
            Section {
                TextField(model.images.isEmpty ? "Nachricht" : "Bildunterschrift", text: $model.words, axis: .vertical)
                    .lineLimit(3...10)
                    .accessibilityIdentifier("share.words")
            }
            Section("Raum") {
                ForEach(model.rooms) { room in
                    Button {
                        model.roomID = room.id
                    } label: {
                        HStack {
                            Text(room.name).foregroundStyle(.primary)
                            Spacer()
                            if model.roomID == room.id {
                                Image(systemName: "checkmark").foregroundStyle(Self.tint).bold()
                            }
                        }
                        .contentShape(Rectangle())
                    }
                    .accessibilityIdentifier("share.room")
                    .accessibilityAddTraits(model.roomID == room.id ? .isSelected : [])
                }
            }
        }
        .disabled(model.state == .sending)
        .sheet(isPresented: $rulesOpen) {
            if let url = URL(string: Brand.rulesURL) {
                #if BETA_APP
                RulesPage(url: url).ignoresSafeArea()
                #else
                NavigationStack {
                    RulesPage(url: url.appending(queryItems: [URLQueryItem(name: "app", value: "1")]))
                        .ignoresSafeArea(edges: .bottom)
                        .navigationTitle("Regeln")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Fertig") { rulesOpen = false } } }
                }
                #endif
            }
        }
    }
}

#if BETA_APP
/// The rules page in Safari's view: an extension opens no app.
private struct RulesPage: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController { SFSafariViewController(url: url) }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) {}
}
#else
/// The rules, this one page: an extension opens no app, and Safari's view would let a reader go
/// from here to any site, which the live app must not offer (its 13+ rating, hub#190).
private struct RulesPage: UIViewRepresentable {
    let url: URL

    func makeCoordinator() -> Coordinator { Coordinator(host: url.host()) }

    func makeUIView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.navigationDelegate = context.coordinator
        view.allowsLinkPreview = false
        view.load(URLRequest(url: url))
        return view
    }

    func updateUIView(_ view: WKWebView, context: Context) {}

    final class Coordinator: NSObject, WKNavigationDelegate {
        let host: String?

        init(host: String?) { self.host = host }

        /// The page and its redirects on its own host; no link is followed.
        func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
            action.navigationType == .other && action.request.url?.host() == host ? .allow : .cancel
        }
    }
}
#endif
