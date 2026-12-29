//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// "Neue Nachricht" under "Direkt" (hub#241): find someone in #one by name, then the request, or the
// conversation there is.

#if DIRECT_MESSAGES
import SwiftUI

struct NewMessageButton: View {
    /// On the Foyer's card, which has no bar to draw the glass behind it as on the iPhone.
    var onCard = false
    let action: () -> Void

    var body: some View {
        Group {
            if onCard {
                Button(action: action) {
                    icon.font(.system(size: 20)).foregroundStyle(Theme.teal).frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .modifier(BackButtonSurface())
            } else {
                Button(action: action) { icon }
            }
        }
        .accessibilityLabel("Neue Nachricht")
        .accessibilityIdentifier("directs.new")
    }

    private var icon: some View { Image(systemName: "square.and.pencil") }
}

/// The people are the search's (MemberSearch): from three letters on, nobody before, and nobody who
/// left that search. Whether someone can be asked is the server's to say, on the tap: asking it for
/// every person found would use up the few questions an account has in a minute.
struct NewMessageSheet: View {
    let session: ChatSession
    @ObservedObject var direct: DirectMessages
    let router: Router
    @StateObject private var search = SiteSearchModel()
    @State private var path: [Person] = []
    @State private var asking: String?
    @State private var refusal: (id: String, text: String)?
    @Environment(\.dismiss) private var dismiss

    private struct Person: Hashable { let id: String; let name: String }

    var body: some View {
        NavigationStack(path: $path) {
            List {
                ForEach(search.members.hits) { hit in
                    VStack(alignment: .leading, spacing: 0) {
                        MemberHitRow(hit: hit) { Task { await choose(hit) } }
                            .opacity(asking == hit.id ? 0.5 : 1)
                        if let refusal, refusal.id == hit.id {
                            Text(refusal.text)
                                .font(.footnote).foregroundStyle(Theme.ink3)
                                .padding(.leading, 68).padding(.trailing, 16).padding(.bottom, 10)
                                .accessibilityIdentifier("newMessage.note")
                        }
                    }
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
                }
                if search.members.hasMore { MemberSearchMore() }
            }
            .listStyle(.plain)
            .scrollDismissesKeyboard(.immediately)
            .overlay { if search.members.hits.isEmpty { MemberSearchStatus(model: search) } }
            .searchable(text: $search.query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Name")
            .autocorrectionDisabled()
            .navigationTitle("Neue Nachricht")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen") { dismiss() }.accessibilityIdentifier("newMessage.cancel")
                }
            }
            .navigationDestination(for: Person.self) { person in
                RequestSheet(userID: person.id, name: person.name, direct: direct) { path = [] } done: {
                    dismiss()
                    router.notice = "Anfrage an \(person.name) gesendet."
                }
            }
        }
        .presentationDragIndicator(.visible)
        .onAppear {
            search.filter = .members
            search.setMemberSearch { [weak session] term in
                guard let session else { throw CancellationError() }
                return try await session.searchMembers(term)
            }
        }
        .onChange(of: search.query) { refusal = nil }
    }

    private func choose(_ hit: MemberHit) async {
        guard asking == nil else { return }
        if let offer = direct.offer(for: hit.id), let route = direct.route(to: offer) { return open(route) }
        asking = hit.id
        refusal = nil
        do {
            try await direct.checkMayAsk(hit.id)
            path = [Person(id: hit.id, name: hit.name)]
        } catch {
            // The server may know of a request or a conversation that this device did not.
            if let offer = direct.offer(for: hit.id), let route = direct.route(to: offer) { open(route) } else {
                refusal = (hit.id, error.message(name: hit.name))
            }
        }
        asking = nil
    }

    private func open(_ route: Router.DirectRoute) {
        dismiss()
        router.openDirect(route)
    }
}
#endif
