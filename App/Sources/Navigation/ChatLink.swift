import Foundation

/// Readable links to rooms and messages on our own domain (Thorsten, 2026-11-17, from Philip's
/// report: "Link kopieren" gave a raw matrix.to link with room ID and via). One form, agreed with
/// the web chat at chat.iphoneblog.de (web columns.ts messagePath; iOS #238 and #287, web #80
/// and #111), which routes the same paths and copies the same links:
///
///   https://chat.iphoneblog.de/r/<room>              the room
///   https://chat.iphoneblog.de/r/<room>/$<event>     a message: a post, a thread root or reply
///
/// Every segment is percent-encoded but A-Za-z0-9 - . _ ~ $. The older fragment form
/// https://chat.iphoneblog.de/#/<room>[/$<event>] is still read, so links shared before keep
/// working.
///
/// <room> is the canonical alias's localpart on our server, else the room ID, percent-encoded.
/// The link carries no thread root: the opener reads the event and opens its thread if it has
/// one, so a link stays right if a message moves into a thread; a thread in the Blog room opens
/// as its Beitragsdiskussion. The chat server's apple-app-site-association names the app for
/// "/r/*" and for "/" with any fragment, so iOS hands both forms to the app when it is installed.
/// matrix.to links to rooms and messages keep working.
///
/// The live app also reads the permanent link domain (hub#107, ios#428):
///
///   https://ipho.fi/r/<room>[/$<event>]             the same path, the same segments
///
/// ipho.fi redirects /r/* to the web chat, so a link outlives the chat's move to
/// www.iphoneblog.de. Its host comes from brand.env (CHAT_LINK_URL); beta's is the test chat.
/// The live app writes its links there too (ios#429), so the chat host above is what beta
/// writes and what older links name.
struct ChatLink: Equatable {
    /// A room by alias (full, "#one-chat:iphoneblog.de") or by ID ("!abc…", room v12 has no server).
    let room: String
    let eventID: String?

    init(room: String, eventID: String? = nil) {
        self.room = room
        self.eventID = eventID
    }

    /// The web chat's origin and our server name, from brand.env.
    static var base: URL { URL(string: Brand.homeserverURL)! } // swiftlint:disable:this force_unwrapping
    static var serverName: String { Brand.serverName }
    /// The origin share links name, from brand.env: live the permanent link domain ipho.fi
    /// (hub#107: ipho.fi/r/* redirects to the web chat, wherever it lives), beta the test chat.
    static var linkBase: URL { URL(string: Brand.chatLinkURL)! } // swiftlint:disable:this force_unwrapping

    // MARK: Build

    /// The link "Link kopieren" copies and "Link teilen" shares, on the brand's link base: live
    /// https://ipho.fi/r/…, beta the test chat (ios#429). `alias` is the room's canonical alias,
    /// if any.
    static func url(roomID: String, alias: String?, eventID: String?) -> URL? {
        url(roomID: roomID, alias: alias, eventID: eventID, linkBase: linkBase)
    }

    /// `linkBase` is there for the tests; the app always writes its own brand's.
    static func url(roomID: String, alias: String?, eventID: String?, linkBase: URL) -> URL? {
        var segments = [roomSegment(roomID: roomID, alias: alias)]
        if let eventID { segments.append(eventID) }
        var components = URLComponents(url: linkBase, resolvingAgainstBaseURL: false)
        components?.percentEncodedPath = "/r/" + segments.map(encode).joined(separator: "/")
        components?.query = nil
        components?.fragment = nil
        return components?.url
    }

    /// An alias on our own server shortens to its localpart; anything else stays the room ID.
    private static func roomSegment(roomID: String, alias: String?) -> String {
        if let alias, alias.hasPrefix("#"), alias.hasSuffix(":" + serverName) {
            return String(alias.dropFirst().dropLast(serverName.count + 1))
        }
        return roomID
    }

    private static let segmentAllowed: CharacterSet = {
        var set = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789")
        set.insert(charactersIn: "-._~$")
        return set
    }()

    private static func encode(_ segment: String) -> String {
        segment.addingPercentEncoding(withAllowedCharacters: segmentAllowed) ?? segment
    }

    // MARK: Parse

    /// Our chat links and matrix.to links to a room or a room's message. Users, other hosts and
    /// the web chat's own view states (#/<room>/t/…) return nil; the caller opens those as before.
    static func parse(_ url: URL) -> ChatLink? { parse(url, linkBase: linkBase) }

    /// `linkBase` is there for the tests; the app always reads its own brand's. (No default
    /// argument: `ChatLink.parse` stays usable as a `(URL) -> ChatLink?`.)
    static func parse(_ url: URL, linkBase: URL) -> ChatLink? {
        guard url.scheme == "https", let host = url.host?.lowercased() else { return nil }
        let fragment = url.fragment(percentEncoded: true) ?? ""
        // The link domain (ipho.fi on live) knows only /r/<room>[/$<event>].
        if host == linkBase.host?.lowercased(), host != base.host?.lowercased() {
            let path = url.path(percentEncoded: true)
            return path.hasPrefix("/r/") ? parseOwn(String(path.dropFirst(3))) : nil
        }
        if host == base.host?.lowercased() {
            let path = url.path(percentEncoded: true)
            // /r/<room>[/$<event>]: the form both apps write (web #80 and #111, iOS #287).
            if path.hasPrefix("/r/") { return parseOwn(String(path.dropFirst(3))) }
            // Only the chat's start page carries fragment links; /app/privacy#… and the like do not.
            guard path == "/" || path.isEmpty else { return nil }
            return parseOwn(fragment)
        }
        if host == "matrix.to" { return parseMatrixTo(fragment) }
        return nil
    }

    /// The person a link names: matrix.to/#/@user:server, also with "?via=…" or a trailing
    /// slash. A tap on such a link in a message opens the person's profile in the app, never the
    /// browser (Philip, #bugs 2026-11-21: a tap on "Dominic" in a thread landed on matrix.to).
    static func userID(_ url: URL) -> String? {
        guard url.scheme == "https", url.host?.lowercased() == "matrix.to" else { return nil }
        let parts = segments(of: url.fragment(percentEncoded: true) ?? "")
        guard parts.count == 1, let user = parts.first, user.hasPrefix("@"),
              let colon = user.firstIndex(of: ":"), colon > user.index(after: user.startIndex),
              user.index(after: colon) < user.endIndex else { return nil }
        return user
    }

    private static func segments(of fragment: String) -> [String] {
        // "?via=…" belongs to matrix.to; our links carry none, but a pasted one may.
        let path = fragment.split(separator: "?", maxSplits: 1).first.map(String.init) ?? ""
        return path.split(separator: "/").map { String($0).removingPercentEncoding ?? String($0) }
    }

    /// Strict Matrix event ID check: starts with "$", bounded length, no path/query/fragment delimiters or traversal.
    static func isValidEventID(_ id: String) -> Bool {
        guard id.hasPrefix("$"), (2...255).contains(id.count), !id.contains("..") else { return false }
        return id.unicodeScalars.allSatisfy { scalar in
            scalar.value > 0x20 && scalar.value < 0x7F && !"/\\?#".unicodeScalars.contains(scalar)
        }
    }

    /// Strict Matrix room ID or alias check: starts with "!" or "#", bounded length, no traversal or delimiters.
    static func isValidRoom(_ room: String) -> Bool {
        guard (room.hasPrefix("!") || room.hasPrefix("#")), (2...255).contains(room.count), !room.contains("..") else { return false }
        return room.dropFirst().unicodeScalars.allSatisfy { scalar in
            scalar.value > 0x20 && scalar.value < 0x7F && !"/\\?#".unicodeScalars.contains(scalar)
        }
    }

    private static func parseOwn(_ fragment: String) -> ChatLink? {
        let parts = segments(of: fragment)
        guard let first = parts.first, parts.count <= 2 else { return nil }
        // A room ID stays as it is; an alias localpart gets our server back.
        let room = first.hasPrefix("!") ? first
            : first.hasPrefix("#") ? (first.contains(":") ? first : "\(first):\(serverName)")
            : "#\(first):\(serverName)"
        guard isValidRoom(room) else { return nil }
        guard parts.count == 2 else { return ChatLink(room: room) }
        guard isValidEventID(parts[1]) else { return nil }
        return ChatLink(room: room, eventID: parts[1])
    }

    private static func parseMatrixTo(_ fragment: String) -> ChatLink? {
        let parts = segments(of: fragment)
        guard let first = parts.first, isValidRoom(first) else { return nil }
        if parts.count == 1 { return ChatLink(room: first) }
        if parts.count == 2, isValidEventID(parts[1]) { return ChatLink(room: first, eventID: parts[1]) }
        return nil
    }
}

/// Where an opened chat link leads, decided from what the server says about its room and event.
/// Pure, so it is tested without a session (ChatLinkTests); ChatSession.open acts on it.
enum ChatLinkTarget: Equatable {
    case room(String)
    /// A message in a room's timeline, scrolled to and highlighted.
    case message(roomID: String, eventID: String)
    /// A thread opened on `eventID` (its root or a reply in it).
    case thread(roomID: String, rootEventID: String, eventID: String)
    /// A thread in the Blog room: the article's Beitragsdiskussion.
    case discussion(rootEventID: String)
    /// A room the reader is not in, or that does not exist for them.
    case noAccess

    /// - Parameters:
    ///   - isJoined: the reader is a member of the room (the Blog room always counts).
    ///   - relation: nil when the event could not be read, .some(nil) for an event in no
    ///     thread, .some(root) for a reply in the thread of `root`.
    static func decide(roomID: String, eventID: String?, isJoined: Bool, isBlog: Bool,
                       relation: String??) -> ChatLinkTarget {
        guard isJoined || isBlog else { return .noAccess }
        guard let eventID else { return .room(roomID) }
        let root: String? = switch relation {
        case .some(.some(let root)): root
        default: nil
        }
        if isBlog {
            // Every post in the Blog room is an article's start post or a reply under it.
            return .discussion(rootEventID: root ?? eventID)
        }
        if let root { return .thread(roomID: roomID, rootEventID: root, eventID: eventID) }
        return .message(roomID: roomID, eventID: eventID)
    }
}
