import XCTest

/// Direct messages (hub#234) for a UI test: the server's part in them, in the proxy, and the other
/// one, the rig's second account. The rooms and invitations are real ones on the test homeserver.
final class DirectMessagesStub {
    static let day = 86_400_000

    private let rig: RedDotsRig
    private let lock = NSLock()
    /// The server's word on whether they are on; `none`: an error, no word at all.
    enum Word { case on, off, none }
    private var says: Word
    var word: Word {
        get { locked { says } }
        set { locked { says = newValue } }
    }
    private var refusal: (status: Int, json: [String: Any])?
    private var requests: [[String: Any]] = []
    /// The rooms in which someone waits for a yes.
    private var theirs: [String] = [], mine: [String] = []

    init(_ rig: RedDotsRig, enabled: Bool = true) {
        self.rig = rig
        says = enabled ? .on : .off
    }

    func attach(to proxy: CuttableProxy) {
        proxy.answer("/_matrix/client/v3/createRoom") { [self] in create($0.body) }
        proxy.answer("/_matrix/client/v3/join/") { [self] in join($0.path) }
    }

    static var now: Int { Int(Date().timeIntervalSince1970 * 1000) }

    // MARK: What the test does

    /// The other one asks. `text` is all the member sees of them before saying yes.
    @discardableResult
    func ask(_ text: String) throws -> String {
        let room = try rig.anna.request(rig.member.userID, text: text)
        locked { theirs.append(room) }
        return room
    }

    /// A request lapses, or the other one takes it back: the invitation is gone.
    func dropRequests() throws {
        for room in locked({ let rooms = theirs; theirs = []; return rooms }) { try rig.anna.kick(rig.member.userID, from: room) }
    }

    /// The other one says yes to the member's request.
    func otherAccepts() throws -> String {
        let room = try XCTUnwrap(locked { mine.last }, "the member asked nobody")
        try rig.anna.accept(room)
        return room
    }

    /// A conversation from before the test, read to its end.
    func haveConversation(_ request: String) throws -> String {
        let room = try rig.anna.openConversation(with: rig.member, request: request)
        try rig.member.readToNewest(in: room, isPrivate: true)
        return room
    }

    /// The other one has left: nobody can write any more.
    func close(_ room: String) throws { try rig.anna.leave(room) }

    /// What the server says to the next question or request for a person.
    func refuse(_ status: Int, _ errcode: String, _ more: [String: Any] = [:]) {
        locked { refusal = (status, more.merging(["errcode": errcode]) { $1 }) }
    }

    /// What the app put into `createRoom`: empty (is it on?), a person (may I ask?), a person and a text.
    var asked: [[String: Any]] { locked { requests } }
    var texts: [String] { asked.compactMap { $0["text"] as? String } }

    var receives: Bool { get throws { try rig.member.accountData("de.iphoneblog.dm_settings")?["receive"] as? Bool ?? true } }
    /// What the app wrote as seen or hidden.
    func marks(_ key: String) -> [String] { ((try? rig.member.accountData("de.iphoneblog.dm_seen"))?[key] as? [String]) ?? [] }

    // MARK: The server's part

    private func locked<T>(_ work: () throws -> T) rethrows -> T {
        lock.lock()
        defer { lock.unlock() }
        return try work()
    }

    private func create(_ body: [String: Any]) -> CuttableProxy.Answer {
        guard let request = body["de.iphoneblog.dm"] as? [String: Any], body["room_version"] as? String == "none" else {
            return .init(status: 400, json: ["errcode": "M_UNSUPPORTED_ROOM_VERSION"])
        }
        locked { requests.append(request) }
        switch word {
        case .on: break
        case .off: return .init(status: 403, json: ["errcode": "M_FORBIDDEN"])
        case .none: return .init(status: 500)
        }
        let noText = CuttableProxy.Answer(status: 400, json: ["errcode": "DE.IPHONEBLOG.DM_TEXT", "text": 140, "lapse_days": 14, "again_days": 30])
        guard let to = request["to"] as? String else { return noText }
        if let refusal = locked({ refusal }) { return .init(status: refusal.status, json: refusal.json) }
        guard let text = request["text"] as? String else { return noText }
        guard let room = try? rig.member.request(to, text: text) else { return .init(status: 500) }
        locked { mine.append(room) }
        return .init(json: ["room_id": room])
    }

    /// The member's yes: the server writes the line for it. Other rooms are joined as ever.
    private func join(_ path: String) -> CuttableProxy.Answer {
        let room = String(path.dropFirst("/_matrix/client/v3/join/".count).split(separator: "?")[0]).removingPercentEncoding ?? ""
        let isRequest = locked { theirs.contains(room) }
        guard (try? isRequest ? rig.member.accept(room) : rig.member.join(room)) != nil else { return .init(status: 403, json: ["errcode": "M_FORBIDDEN"]) }
        locked { theirs.removeAll { $0 == room } }
        return .init(json: ["room_id": room])
    }
}
