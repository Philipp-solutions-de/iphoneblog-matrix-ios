import Foundation

/// **A room that is not known here is looked for, and no other opens in its place** (ios#659). A push,
/// a room shortcut or a link can lead to a room #one's list does not have: a request for a direct
/// message, a conversation accepted on another device a moment ago, a room this account has left. The
/// #one tab shows the bar's first room then, a public one, and an answer written there goes to
/// everyone.
///
/// So the server is asked what the room is. The place opens as soon as that is known, unless the
/// reader went elsewhere meanwhile; if there is nothing to open, the app stays where it is and says so.
@MainActor
final class RoomFinder {
    /// What the finder needs of the session; tests give their own (RoomFinderTests).
    struct Host {
        /// The room opens as a room or as a conversation.
        let opens: (_ roomID: String) -> Bool
        /// An open request, or nil. Without a room ID: the requests there are.
        let request: (_ roomID: String?) -> Router.DirectRoute?
        /// Asks the server for the direct messages. False: no answer.
        let askDirects: (_ isFirst: Bool) async -> Bool
        /// Loads #one's rooms again: one may be new. False: the server has not named them yet.
        let askRooms: (_ isFirst: Bool) async -> Bool
        /// This account is in it, though #one's list does not have it.
        let isJoined: (_ roomID: String) -> Bool
        /// Direct messages are on: "Direkt" is there to go to.
        let hasDirects: () -> Bool
        /// Between two questions.
        var pause: Duration = .seconds(1)
        /// A message can be told of before the sync has brought its room: so long it is waited for,
        /// although the server has answered.
        var questions = 10
        /// Without an answer.
        var questionsWithoutAnswer = 30
    }

    enum Words {
        static let waiting = "Das öffnet sich, sobald der Server antwortet."
        static let noAnswer = "Der Server hat noch nicht geantwortet. Versuch es später noch einmal."
        static let noRoom = "Diesen Raum kannst du nicht öffnen. Vielleicht bist du dort nicht Mitglied."
        static let noRequest = "Diese Anfrage ist nicht mehr offen."
    }

    private let router: Router
    private let host: Host
    private(set) var search: Task<Void, Never>?
    /// Rooms outside #one that the Foyer shows all the same. The iPhone's room bar cannot.
    private var foyerOnly: Set<String> = []

    init(router: Router, host: Host) {
        self.router = router
        self.host = host
    }

    func stop() { search?.cancel() }

    /// A place in `roomID` is to open. False: the room is known, nothing to do here. True: it is looked
    /// for, and `open` runs once it is known.
    func takes(_ roomID: String, from origin: Router.Origin, open: @escaping @MainActor () -> Void) -> Bool {
        search?.cancel()
        guard !host.opens(roomID), !(router.wide && foyerOnly.contains(roomID)) else { return false }
        look(for: roomID, isRequest: false, waitsForSync: origin == .outside, open: open)
        return true
    }

    /// A push for a request. Nil: it did not say which.
    func openRequest(_ roomID: String?, open: @escaping @MainActor () -> Void) {
        search?.cancel()
        // Accepted meanwhile: the conversation.
        if let roomID, host.opens(roomID) { return open() }
        look(for: roomID, isRequest: true, waitsForSync: false, open: open)
    }

    private func look(for roomID: String?, isRequest: Bool, waitsForSync: Bool, open: @escaping @MainActor () -> Void) {
        if let request = host.request(roomID) { return router.openDirect(request) }
        // Else the launch's own change of tab looks like the reader's, and the search ends (`Spot`).
        router.endLaunch()
        let host = host
        search = Task { [weak self, router] in
            var spot = Spot(router), questions = 0, hasAnswer = false
            defer { if router.notice == Words.waiting { router.notice = nil } }
            /// True: this is over, the place is open or the reader is elsewhere.
            @MainActor func isDone() -> Bool {
                guard self != nil, !Task.isCancelled, spot.isStill(router) else { return true }
                if let roomID, host.opens(roomID) { open(); return true }
                if let request = host.request(roomID) { router.openDirect(request); return true }
                return false
            }
            while true {
                // Before the question: a room the sync brings meanwhile was not asked about.
                let isJoined = !isRequest && roomID.map(host.isJoined) == true
                var answered = await host.askDirects(questions == 0)
                if isDone() { return }
                if !isRequest {
                    let named = await host.askRooms(questions == 0)
                    if isDone() { return }
                    answered = answered && named
                }
                hasAnswer = hasAnswer || answered
                questions += 1
                if answered, isJoined, router.wide, let roomID {
                    self?.foyerOnly.insert(roomID)
                    return open()
                }
                if answered, !waitsForSync || questions >= host.questions { break }
                if questions >= host.questionsWithoutAnswer { break }
                if questions == 2 { router.notice = Words.waiting }
                try? await Task.sleep(for: host.pause)
            }
            guard hasAnswer else { return router.notice = Words.noAnswer }
            if isRequest, host.hasDirects() { router.openDirects() }
            router.notice = isRequest ? Words.noRequest : Words.noRoom
        }
    }

    /// Where the reader is. A layout that settles while the app starts moves the tab too; that is not
    /// the reader.
    private struct Spot: Equatable {
        var wide: Bool, tab: Router.Tab, places: [AnyHashable]

        @MainActor init(_ router: Router) {
            wide = router.wide
            tab = router.tab
            places = [router.places.chatPath, router.places.foyerPath, router.places.forYouPath, router.places.blogPath]
        }

        @MainActor mutating func isStill(_ router: Router) -> Bool {
            let now = Spot(router)
            defer { self = now }
            return now == self || now.wide != wide
        }
    }
}

extension ChatSession {
    /// Which rooms open, and what the server says of the others.
    func makeRoomFinder() -> RoomFinder {
        RoomFinder(router: router, host: .init(
            opens: { [weak self] room in
                guard let self else { return false }
                return room == blogRoomID || oneRooms.contains { $0.id == room } || directMessages.isConversation(room)
            },
            request: { [weak self] in self?.directMessages.route(toRequest: $0) },
            askDirects: { [weak self] in await self?.directMessages.lookNow(isFirst: $0) ?? false },
            askRooms: { [weak self] isFirst in
                if isFirst { await self?.loadOneRooms() }
                return self.map { $0.hasOneRoomsAnswer && !$0.isBlogUnknown } ?? false
            },
            isJoined: { [weak self] room in self?.rooms.rooms.contains { $0.id == room } == true },
            hasDirects: { [weak self] in self?.directMessages.isOn == true }))
    }
}
