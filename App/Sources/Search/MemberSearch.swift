import IBChatKit
import MatrixRustSDK
import SwiftUI

/// The search's filter "Mitglieder" (hub#206): someone in #one, found by name. The chat server's
/// user directory answers; there is no list and no total, and nothing shows before three letters.
struct MemberHit: Identifiable, Equatable, Sendable {
    /// The Matrix user ID; never shown.
    let id: String
    let name: String
    /// The name and "@anna", with what matched marked.
    let shownName: AttributedString
    let shownHandle: AttributedString
}

struct MemberSearchPage: Equatable, Sendable {
    var hits: [MemberHit] = []
    /// The server knows more matches than it sent.
    var hasMore = false
}

enum MemberSearch {
    static let path = "/_matrix/client/v3/user_directory/search"
    static let minimumLength = 3
    static let limit = 30
    /// Longer than the site search's: Synapse counts these requests per account.
    static let typingPause: Duration = .milliseconds(300)

    /// What goes to the server: without the "@" of a handle. nil below three letters.
    static func term(_ query: String) -> String? {
        let term = query.trimmingCharacters(in: .whitespacesAndNewlines).drop { $0 == "@" }
        guard term.filter({ $0.isLetter || $0.isNumber }).count >= minimumLength else { return nil }
        return String(term.prefix(100))
    }

    private struct Response: Decodable {
        struct User: Decodable { // swiftlint:disable identifier_name
            let user_id: String
            let display_name: String?
        } // swiftlint:enable identifier_name
        let results: [User]
        let limited: Bool?
        /// The server's word that its rules hold for this answer; Matrix's own search never says it.
        let offered: Bool?
        enum CodingKeys: String, CodingKey { case results, limited, offered = "de.iphoneblog.member_search" }
    }

    /// The answer came without the server's word: nobody in it may be shown.
    struct NotOffered: Error {}

    static func body(_ term: String) throws -> Data {
        try JSONSerialization.data(withJSONObject: ["search_term": term, "limit": limit])
    }

    /// Whether an answer says that the server has the search. Anything unknown is a no.
    static func word(_ data: Data, _ status: Int) -> MemberSearchOffer.Word {
        switch status {
        case 200: (try? JSONDecoder().decode(Response.self, from: data))?.offered == true ? .yes : .no
        case 401, 408, 429, 500...: .noAnswer
        default: .no
        }
    }

    static func page(_ data: Data, term: String, leavingOut isLeftOut: (String) -> Bool) throws -> MemberSearchPage {
        let answer = try JSONDecoder().decode(Response.self, from: data)
        guard answer.offered == true else { throw NotOffered() }
        var seen = Set<String>()
        let hits = answer.results.filter { seen.insert($0.user_id).inserted && !isLeftOut($0.user_id) }.map { user in
            let name = UserIDText.name(user.display_name, userID: user.user_id)
            let shownName = marked(name, term)
            let handle = UserIDText.shownID(user.user_id)
            // One mark says why the person is here: the handle's only when the name has none.
            return MemberHit(id: user.user_id, name: name, shownName: shownName.text,
                             shownHandle: shownName.found ? AttributedString(handle) : marked(handle, term).text)
        }
        return MemberSearchPage(hits: hits, hasMore: answer.limited ?? false)
    }

    /// Marks each word of `term` where a word of `text` begins with it, as the server matches.
    static func marked(_ text: String, _ term: String) -> (text: AttributedString, found: Bool) {
        var result = AttributedString(text)
        var found = false
        for word in term.split(whereSeparator: \.isWhitespace) {
            var from = text.startIndex
            while let range = text.range(of: word, options: [.caseInsensitive, .diacriticInsensitive], range: from..<text.endIndex) {
                let isStart = range.lowerBound == text.startIndex || {
                    let before = text[text.index(before: range.lowerBound)]
                    return !before.isLetter && !before.isNumber
                }()
                if isStart, let marks = Range(range, in: result) {
                    result[marks].foregroundColor = Theme.teal
                    found = true
                }
                from = range.upperBound
            }
        }
        return (result, found)
    }
}

extension ChatSession {
    /// Who has the name. The server leaves out who is hidden; the app those it knows: the reader,
    /// people they blocked, bots, deleted accounts and authors imported from Slack.
    /// Every answer has to say that the server's rules hold; one that does not ends the search.
    func searchMembers(_ term: String) async throws -> MemberSearchPage {
        guard memberSearch.isOn else { throw MemberSearch.NotOffered() }
        let (data, status) = try await call("POST", MemberSearch.path, body: try MemberSearch.body(term))
        switch status {
        case 200: break
        case 429: throw SiteSearchError.rate
        case 503: throw SiteSearchError.down
        default: throw SiteSearchError.failed
        }
        let blocked = Set((try? await client.ignoredUsers()) ?? []).union(mentions.blocked), bots = SharedStorage.bots, me = userID
        do {
            return try MemberSearch.page(data, term: term) { person in
                !ContactShare.canShare(with: person, me: me) || blocked.contains(person) || bots.contains(person)
                    || DeletedAccounts.isDeleted(person) || ImportedAuthor.isImported(person)
            }
        } catch {
            memberSearch.sayNo()
            throw error
        }
    }
}

/// One person: picture, name and handle. A tap opens the profile.
struct MemberHitRow: View {
    let hit: MemberHit
    let open: () -> Void

    var body: some View {
        Button(action: open) {
            HStack(spacing: 12) {
                MemberAvatar(userID: hit.id, name: hit.name, size: 40)
                VStack(alignment: .leading, spacing: 1) {
                    Text(hit.shownName).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
                    Text(hit.shownHandle).font(.system(size: 14)).foregroundStyle(Theme.ink3)
                }
                .lineLimit(1)
                Spacer(minLength: 8)
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
            .frame(minHeight: 56)
            .contentShape(Rectangle())
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier("member-search.hit")
    }
}

struct MemberSearchMore: View {
    var body: some View {
        Text("Es gibt noch mehr. Schreib mehr vom Namen.")
            .font(.system(size: 14)).foregroundStyle(Theme.ink3)
            .frame(maxWidth: .infinity)
            .listRowSeparator(.hidden)
            .accessibilityIdentifier("member-search.more")
    }
}

/// The filter "Mitglieder" without a hit.
struct MemberSearchStatus: View {
    @ObservedObject var model: SiteSearchModel

    var body: some View {
        if model.state == .idle {
            ContentUnavailableView("Wen suchst du?", systemImage: "person.2",
                                   description: Text("Gib mindestens drei Buchstaben des Namens ein."))
        } else if model.state == .done {
            ContentUnavailableView("Kein Treffer", systemImage: "person.2",
                                   description: Text("Wer sich ausgeblendet hat, steht nicht in der Suche."))
        } else {
            SiteSearchStatus(model: model)
        }
    }
}
