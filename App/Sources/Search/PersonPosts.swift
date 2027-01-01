//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only

import OSLog
import SwiftUI

/// What one person wrote, newest first, for their profile (hub#236). The search API answers, with the hits
/// of the search. Whose messages a reader sees is the server's business: an empty answer does not say why.
/// The person stands in the request's body only, never in an address or a log.
enum PersonPosts {
    static let path = "/_iphoneblog/v1/search/person"
    static let limit = 20

    struct Page: Equatable, Sendable {
        var hits: [SiteSearchHit] = []
        /// Goes back as it came, for what is older. nil at the end.
        var next: String?
    }

    private struct Response: Decodable {
        let hits: [SiteSearchResponse.Hit]
        let next: String?
    }

    static func body(_ person: String, before: String? = nil, limit: Int = limit) throws -> Data {
        var body: [String: Any] = ["user_id": person, "limit": limit]
        if let before { body["before"] = before }
        return try JSONSerialization.data(withJSONObject: body)
    }

    /// Whether the server has the lists, and for this reader. Anything unknown is a no.
    static func word(_ data: Data, _ status: Int) -> ServerOffer.Word {
        switch status {
        case 200: (try? JSONDecoder().decode(Response.self, from: data)) == nil ? .no : .yes
        case 401, 408, 429, 500...: .noAnswer
        default: .no
        }
    }

    /// Off the main thread, as the search's own answers are.
    static func page(_ data: Data) async throws -> Page {
        let answer = try JSONDecoder().decode(Response.self, from: data)
        return Page(hits: SiteSearchPage.prepare(answer.hits).filter { $0.kind == .chat || $0.kind == .discussion }, next: answer.next)
    }

    /// Whether this person's profile has the row. People from the old Slack have no list, and whoever the
    /// reader blocked shows nothing.
    static func isShown(for person: String, offered: Bool, blocked: Bool) -> Bool {
        offered && !blocked && !ImportedAuthor.isImported(person) && !DeletedAccounts.isDeleted(person) && !SharedStorage.bots.contains(person)
    }
}

extension ChatSession {
    func attachPersonPosts() {
        personPosts.attach(.init(
            ask: { [weak self] in
                // About oneself: it says nothing about anybody else.
                guard let self, let (data, status) = try? await call("POST", PersonPosts.path, body: try PersonPosts.body(userID, limit: 1)) else { return .noAnswer }
                return PersonPosts.word(data, status)
            },
            isMember: { [weak self] in
                guard let self, router.membershipKnown else { return nil }
                return router.isMember
            },
            show: { [weak self] in self?.router.hasPersonPosts = $0 }))
    }

    func posts(of person: String, before: String?) async throws -> PersonPosts.Page {
        let (data, status) = try await call("POST", PersonPosts.path, body: try PersonPosts.body(person, before: before))
        guard status == 200 else {
            if PersonPosts.word(data, status) == .no { personPosts.sayNo() }
            throw SiteSearchError.failed
        }
        return try await PersonPosts.page(data)
    }
}

@MainActor
final class PersonPostsModel: ObservableObject {
    enum State: Equatable {
        case loading, failed, done
        /// One's own list, turned off: empty for oneself too.
        case off
    }

    @Published private(set) var state = State.loading
    @Published private(set) var hits: [SiteSearchHit] = []
    /// Where the older ones start; nil at the end.
    @Published private(set) var next: String?
    @Published private(set) var moreFailed = false

    private let load: (_ before: String?) async throws -> PersonPosts.Page
    /// Whether this is one's own list and turned off.
    private let isOff: () async -> Bool
    private let log = Logger(subsystem: Brand.bundleID, category: "person-posts")

    init(load: @escaping (_ before: String?) async throws -> PersonPosts.Page, isOff: @escaping () async -> Bool) {
        self.load = load
        self.isOff = isOff
    }

    convenience init(person: String, session: ChatSession) {
        self.init(load: { try await session.posts(of: person, before: $0) }, isOff: {
            guard person == session.userID else { return false }
            let setting = AccountSwitch(.personPosts, session: session)
            await setting.refresh()
            return setting.isOn == false
        })
    }

    func start() async {
        guard state == .loading || state == .failed else { return }
        state = .loading
        do {
            let page = try await load(nil)
            let isOff = page.hits.isEmpty ? await isOff() : false
            (hits, next, state) = (page.hits, page.next, isOff ? .off : .done)
        } catch {
            guard !Self.isCancelled(error) else { return }
            log.error("no list: \(String(describing: error), privacy: .public)")
            state = .failed
        }
    }

    func loadMore() async {
        guard let before = next else { return }
        moreFailed = false
        do {
            let page = try await load(before)
            guard next == before else { return }
            hits += page.hits
            next = page.next
        } catch {
            guard !Self.isCancelled(error) else { return }
            log.error("no more of the list: \(String(describing: error), privacy: .public)")
            moreFailed = true
        }
    }

    private static func isCancelled(_ error: Error) -> Bool { error is CancellationError || (error as? URLError)?.code == .cancelled }
}

/// "Beiträge" behind a person's profile: the search's rows. A tap opens the message where it stands.
struct PersonPostsView: View {
    @StateObject private var model: PersonPostsModel
    private let name: String
    private let open: (SiteSearchHit) -> Void

    init(person: String, name: String, session: ChatSession, open: @escaping (SiteSearchHit) -> Void) {
        _model = StateObject(wrappedValue: PersonPostsModel(person: person, session: session))
        self.name = name
        self.open = open
    }

    var body: some View {
        Group {
            switch model.state {
            case .loading: ProgressView().accessibilityIdentifier("person-posts.loading")
            case .failed:
                ContentUnavailableView {
                    Label("Gerade nicht erreichbar", systemImage: "wifi.exclamationmark")
                } actions: {
                    again { await model.start() }
                }
            case .off:
                ContentUnavailableView("Deine Liste ist ausgeschaltet", systemImage: "text.bubble",
                                       description: Text("Du schaltest sie unter Ich › Privatsphäre wieder ein."))
            case .done where model.hits.isEmpty && model.next == nil:
                ContentUnavailableView("Keine Beiträge", systemImage: "text.bubble")
            case .done: list
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
        .navigationTitle("Beiträge von \(name)")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.start() }
    }

    private var list: some View {
        List {
            ForEach(model.hits) { hit in
                SiteSearchHitCell(hit: hit, open: open)
                    .listRowInsets(EdgeInsets(top: 0, leading: 4, bottom: 0, trailing: 4))
            }
            if model.next != nil {
                Group {
                    if model.moreFailed { again { await model.loadMore() } } else {
                        // Again for every page, also when the last one brought nothing to show.
                        ProgressView().id(model.next).task(id: model.next) { await model.loadMore() }
                    }
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain)
        .accessibilityIdentifier("person-posts.list")
    }

    private func again(_ work: @escaping () async -> Void) -> some View {
        Button("Noch einmal") { Task { await work() } }
            .buttonStyle(.bordered)
            .accessibilityIdentifier("person-posts.again")
    }
}
