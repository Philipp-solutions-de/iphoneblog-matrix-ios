import XCTest

/// The chat server's word that it has the member search (hub#206), for the test homeserver, whose own
/// search says nothing. The search itself is the homeserver's, asked by the test.
final class MemberSearchStub {
    /// What the app hears: that the rules hold, an answer without that word, or an error.
    enum Word { case on, off, error }

    static let path = "/_matrix/client/v3/user_directory/search"
    private let server: TestServer
    private let lock = NSLock()
    private var says: Word
    private var asked: [String] = []

    init(_ server: TestServer, _ word: Word = .on) {
        self.server = server
        says = word
    }

    var word: Word {
        get { lock.withLock { says } }
        set { lock.withLock { says = newValue } }
    }
    /// The words the app searched for; empty ones are its question whether there is a search.
    var terms: [String] { lock.withLock { asked } }

    func attach(to proxy: CuttableProxy) {
        proxy.answer(Self.path) { [self] request in
            lock.withLock { asked.append(request.body["search_term"] as? String ?? "") }
            guard word != .error, var answer = try? server.searchPeople(request.body) else { return .init(status: 500) }
            if word == .on { answer["de.iphoneblog.member_search"] = true }
            return .init(json: answer)
        }
    }
}
