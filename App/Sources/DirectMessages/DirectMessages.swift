//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Direct messages of this account** (hub#234): whether they are on, the requests, which rooms are
// conversations, and whether a request has not been seen yet. Everything the app shows of them asks
// here; off (by the build, the server, or no membership) there is nothing to show, and every room
// behaves as before.

#if DIRECT_MESSAGES
import Combine
import Foundation

@MainActor
final class DirectMessages: ObservableObject {
    /// What the model needs of the session; tests give their own (DirectMessagesTests).
    struct Host {
        let server: DirectMessagesServer
        /// Only members of #one have direct messages. Nil until the app knows: the last answer stays.
        let isMember: () -> Bool?
        /// The joined rooms outside #one and the Blog room.
        let otherRooms: () -> Set<String>
        /// A number that moves when an invitation, a room or its members change. From the device's
        /// own store, asked every few seconds; the server is asked only then.
        let revision: () async -> Int
        /// The marks as the last sync left them.
        let marks: () async -> DirectMessagesMarks
        let name: (_ userID: String) async -> String
        /// The rooms of the open requests, whenever the server's word on them is fresh.
        var openRequests: (Set<String>) -> Void = { _ in }
        var pause: Duration = .seconds(3)
        var now: () -> Date = { .now }

        var userID: String { server.userID }
    }

    /// Nil while direct messages are off.
    @Published private(set) var answer: DirectMessagesAnswer?
    /// The rooms that are conversations; empty while direct messages are off.
    @Published private(set) var conversationIDs: Set<String> = []
    /// A request this account has not looked at on any device: the small dot. Never a number.
    @Published private(set) var hasNewRequest = false
    /// Names of the people in `answer`.
    @Published private(set) var names: [String: String] = [:]

    /// The event of the yes in each conversation, asked for once.
    @Published private(set) var yes: [String: String] = [:]

    var isOn: Bool { answer != nil }
    /// The open requests this account has not declined on any device, none from someone it blocked.
    var requests: [DirectMessagesAnswer.Received] {
        answer?.received.filter { !blocked.contains($0.from) && (!marks.hidden.contains($0.id) || takenBack.contains($0.id)) } ?? []
    }
    var waiting: [DirectMessagesAnswer.Sent] { answer?.waiting(at: host?.now() ?? .now) ?? [] }

    /// Who this account blocked, in any client. The server leaves their invitations out too, but the
    /// app asks it only when something moved here.
    @Published private var blocked: Set<String> = []

    /// Every room known as a conversation, also while direct messages are off.
    private var rooms: Set<String> = []
    /// Published, as all that `requests` comes from: a no here or on another device takes its row at once.
    @Published private var marks = DirectMessagesMarks()
    /// What of `marks` has not gone out yet.
    private var unsent = DirectMessagesMarks()
    /// Declined before, shown again because its sender was to be asked: the answer to it is the way.
    @Published private var takenBack: Set<String> = []
    /// The server's word that they are on, and when it was asked: kept for a day, and over a start
    /// only until the server has answered again.
    private var limits: DirectMessagesAnswer.Limits?
    private var askedAt: Date?
    /// Whether it has answered since this start.
    private var hasAskedHere = false
    /// The revision the answer belongs to; nil: ask in any case.
    private var answeredRevision: Int?
    /// The rooms the answer was asked about. The room list names a new one a moment after the store
    /// that `revision` comes from, so a room that was missing from the question asks once more.
    private var askedRooms: Set<String> = []
    /// The answer is from since the app came to the front, not one kept from before.
    private var isFresh = false
    private var nextTry = Date.distantPast
    private var failures = 0
    /// The question whether they are on waits on its own: without an answer to it the last one
    /// holds, and new requests still come.
    private var nextSwitch = Date.distantPast
    private var switchFailures = 0
    /// The next question for a yes that is still missing.
    private var nextYes = Date.distantPast
    private var asking: Task<Void, Never>?
    private var askingSwitch: Task<Void, Never>?
    private var looking: Task<Void, Never>?
    /// Waits for the next request of this account to lapse.
    private var lapsing: Task<Void, Never>?
    private var inFront = false
    private(set) var host: Host?
    private let isBuiltIn: Bool

    init(isBuiltIn: Bool = Brand.directMessages) { self.isBuiltIn = isBuiltIn }

    // MARK: Start and end

    /// The last answer for this account shows at once; the server's replaces it.
    func attach(_ host: Host) {
        guard isBuiltIn else { return }
        self.host = host
        let kept = Kept.load(userID: host.userID)
        rooms = kept.rooms
        marks = kept.marks
        unsent = kept.unsent
        names = kept.names
        yes = kept.yes
        limits = kept.limits
        askedAt = kept.askedAt
        hasAskedHere = false
        answer = kept.answer
        publish()
    }

    func setInFront(_ inFront: Bool) {
        self.inFront = inFront && host != nil
        isFresh = false
        if self.inFront, limits == nil, let host, let askedAt, host.now().timeIntervalSince(askedAt) >= Self.offLasts { hasAskedHere = false }
        nextTry = .distantPast
        nextSwitch = .distantPast
        nextYes = .distantPast
        answeredRevision = nil
        guard self.inFront, looking == nil else { return }
        looking = Task { [weak self] in
            while let self, self.inFront, !Task.isCancelled {
                await look()
                try? await Task.sleep(for: host?.pause ?? .seconds(3))
            }
            self?.looking = nil
        }
    }

    func stop() {
        inFront = false
        looking?.cancel()
        asking?.cancel()
        lapsing?.cancel()
        host = nil
        answer = nil
        limits = nil
        askedAt = nil
        answeredRevision = nil
        askedRooms = []
        rooms = []
        marks = .init()
        unsent = .init()
        takenBack = []
        blocked = []
        yes = [:]
        nextYes = .distantPast
        publish()
    }

    // MARK: Looking

    /// One look for what is new. The server is asked whether they are on at every start of the app and
    /// then once a day; after a no also when the app comes back to the front (ios#656), so turned on
    /// shows without a restart. It is asked for the rooms when something moved, at the start, and again
    /// after no answer.
    func look() async {
        guard let host else { return }
        guard let isMember = host.isMember() else { return }
        guard isMember else { return turnOff() }
        if mustAskSwitch, host.now() >= nextSwitch { await askSwitch() }
        guard limits != nil, self.host != nil else { return }
        let elsewhere = await host.marks()
        guard self.host != nil else { return }
        // Nothing is ever taken back: an older entry of another device adds nothing.
        let new = marks.adding(elsewhere.only(Set(answer?.received.map(\.id) ?? [])))
        if new != marks {
            marks = new
            publish()
        }
        if !unsent.isEmpty { await writeMarks() }
        let revision = await host.revision()
        let isNew = !host.otherRooms().isSubset(of: askedRooms)
        if answer == nil || revision != answeredRevision || isNew, host.now() >= nextTry { await refresh(revision) }
        await loadYes()
    }

    /// The server writes the yes a moment after the other one joined, so a missing one is asked for
    /// again, a minute later.
    private func loadYes() async {
        guard let host, let answer, host.now() >= nextYes else { return }
        for room in answer.conversations.map(\.roomID) where yes[room] == nil {
            nextYes = host.now().addingTimeInterval(60)
            let event = await host.server.yes(in: room)
            guard self.host != nil else { return }
            if let event { yes[room] = event }
        }
        keep()
    }

    private static let switchLasts: TimeInterval = 86_400
    /// Going back and forth between apps asks no more often than this. The question is a refused
    /// `createRoom`, and an account has only a few of those in a minute.
    private static let offLasts: TimeInterval = 15 * 60

    private var mustAskSwitch: Bool {
        guard hasAskedHere, let askedAt, let host else { return true }
        return host.now().timeIntervalSince(askedAt) >= Self.switchLasts || host.now() < askedAt
    }

    /// Something led to a room that nobody knows here (RoomFinder): the server says now whether they
    /// are on, if the last word was no, and what is open. False: it has not answered.
    func lookNow(isFirst: Bool) async -> Bool {
        guard isBuiltIn else { return true }
        guard let host, let isMember = host.isMember() else { return false }
        guard isMember else { return true }
        if isFirst, limits == nil { hasAskedHere = false }
        if mustAskSwitch, isFirst || host.now() >= nextSwitch { await askSwitch() }
        guard limits != nil else { return hasAskedHere }
        // An answer on its way may be from before what led here.
        await asking?.value
        answeredRevision = nil
        await refresh()
        return answeredRevision != nil
    }

    /// Where an open request is read: alone it is all of "Anfragen". Nil: none, or not this one.
    func route(toRequest id: String?) -> Router.DirectRoute? {
        guard let id else { return requests.isEmpty ? nil : .requests }
        guard requests.contains(where: { $0.id == id }) else { return waiting.contains { $0.id == id } ? .sent(id) : nil }
        return requests.count == 1 ? .requests : .request(id)
    }

    /// Those who ask meanwhile share the answer.
    private func askSwitch() async {
        if let askingSwitch { return await askingSwitch.value }
        let task = Task { await askForSwitch() }
        askingSwitch = task
        await task.value
        askingSwitch = nil
    }

    private func askForSwitch() async {
        guard let host else { return }
        let answer = await host.server.isOn()
        guard self.host != nil else { return }
        switch answer {
        case .noAnswer:
            switchFailures += 1
            nextSwitch = pause(after: switchFailures)
            return
        case .off:
            turnOff()
            askedAt = host.now()
        case .on(let limits):
            self.limits = limits
            self.answer?.limits = limits
            askedAt = host.now()
        }
        hasAskedHere = true
        switchFailures = 0
        keep()
    }

    private func turnOff() {
        guard limits != nil || answer != nil || askedAt != nil else { return }
        limits = nil
        askedAt = nil
        answer = nil
        publish()
    }

    /// Asks the server for the rooms; those who ask meanwhile share the answer.
    func refresh(_ revision: Int? = nil) async {
        if let asking { return await asking.value }
        let task = Task { [weak self] in
            guard let self, let host, let limits else { return }
            let revision = if let revision { revision } else { await host.revision() }
            let ours = rooms.union(answer?.sent.map(\.id) ?? [])
            let asked = host.otherRooms().union(ours)
            let look = await host.server.look(at: asked, known: rooms, lapseDays: limits.lapseDays)
            guard self.host != nil, self.limits != nil else { return }
            guard let look else { return failed() }
            take(look, limits: limits)
            answeredRevision = revision
            askedRooms = asked
        }
        asking = task
        await task.value
        asking = nil
        await loadNames()
    }

    private func failed() {
        failures += 1
        nextTry = pause(after: failures)
    }

    private func pause(after failures: Int) -> Date {
        (host?.now() ?? .now).addingTimeInterval(min(300, 5 * pow(2, Double(failures - 1))))
    }

    private func take(_ look: DirectMessagesServer.Look, limits: DirectMessagesAnswer.Limits) {
        // The sentence of a request that was declined elsewhere may be gone from the room.
        let texts = Dictionary((answer?.sent ?? []).map { ($0.id, $0.text) }) { first, _ in first }
        let sent = look.sent.map { $0.text.isEmpty ? .init(id: $0.id, to: $0.to, text: texts[$0.id] ?? "", sentTS: $0.sentTS, lapsesTS: $0.lapsesTS) : $0 }
        answer = .init(limits: limits, receive: look.receive, received: look.received, sent: sent, conversations: look.conversations)
        rooms.formUnion(look.conversations.map(\.roomID))
        // Only open requests are remembered.
        marks = marks.adding(look.marks).only(Set(look.received.map(\.id)))
        takenBack.formIntersection(look.received.map(\.id))
        failures = 0
        isFresh = true
        publish()
    }

    private func loadNames() async {
        guard let answer, let host else { return }
        let people = Set(answer.received.map(\.from) + answer.sent.map(\.to) + answer.conversations.map(\.with))
        for person in people.sorted() {
            let name = await host.name(person)
            guard self.host != nil else { return }
            if names[person] != name { names[person] = name }
        }
        keep()
    }

    private func publish() {
        let ids = isOn ? rooms : []
        if ids != conversationIDs { conversationIDs = ids }
        let isNew = requests.contains { !marks.seen.contains($0.id) }
        if isNew != hasNewRequest { hasNewRequest = isNew }
        if isFresh, isOn { host?.openRequests(Set(requests.map(\.id))) }
        // Also while direct messages are off: receipts there stay private (ReceiptRule).
        if host != nil { SharedStorage.conversations = rooms }
        keep()
        waitForLapse()
    }

    /// `waiting` leaves a lapsed request out by itself, but nobody would look at that moment (ios#621).
    private func waitForLapse() {
        lapsing?.cancel()
        guard let host, let next = waiting.map(\.lapsesTS).min() else { return lapsing = nil }
        lapsing = Task { [weak self] in
            while !Task.isCancelled {
                let left = Double(next) / 1000 - host.now().timeIntervalSince1970
                guard left > 0 else { self?.lapsed(); return }
                try? await Task.sleep(for: .seconds(left))
            }
        }
    }

    private func lapsed() {
        objectWillChange.send()
        waitForLapse()
    }

    func setBlocked(_ people: Set<String>) {
        guard people != blocked else { return }
        blocked = people
        publish()
    }

    // MARK: Seen and declined

    /// "Anfragen" is open and shows the whole text: the dot goes on every device, the requests stay.
    func markSeen() {
        guard hasNewRequest else { return }
        add(.init(seen: Set(requests.map(\.id))))
    }

    /// One of several, opened by itself from its notification or a profile.
    func markSeen(_ id: String) {
        guard !marks.seen.contains(id), requests.contains(where: { $0.id == id }) else { return }
        add(.init(seen: [id]))
    }

    /// Hidden on all of this account's devices and nothing more: leaving the room would tell the
    /// other one. Without a network it goes out later.
    func decline(_ request: DirectMessagesAnswer.Received) {
        takenBack.remove(request.id)
        add(.init(hidden: [request.id]))
    }

    private func add(_ new: DirectMessagesMarks) {
        marks = marks.adding(new)
        unsent = unsent.adding(new)
        publish()
        Task { await writeMarks() }
    }

    private func writeMarks() async {
        guard let host, !unsent.isEmpty else { return }
        let sending = unsent
        guard await host.server.write(sending), self.host != nil else { return }
        unsent = unsent.without(sending)
        keep()
    }

    // MARK: Asking and answering

    /// What the profile offers, by what is known here; nil: nothing.
    func offer(for userID: String) -> DirectMessageOffer? {
        guard let answer, userID != host?.userID else { return nil }
        // After one of the two has left, a new request can follow.
        if let talk = answer.conversations.first(where: { $0.with == userID && $0.writable }) { return .conversation(roomID: talk.roomID) }
        if let sent = waiting.first(where: { $0.to == userID }) { return .waiting(sent) }
        if let request = requests.first(where: { $0.from == userID }) { return .answer(request) }
        return .ask
    }

    /// The same with the server's word on a request, for a place that leaves out whom one cannot write
    /// to. The question costs one of the few rooms an account may create in a minute, so only the
    /// sheet for moderators asks it unasked. Without an answer, or after too many questions, it is
    /// offered: sending says what is wrong.
    func offerNow(for userID: String) async -> DirectMessageOffer? {
        guard isOn, !blocked.contains(userID), let offer = offer(for: userID) else { return nil }
        guard offer == .ask else { return offer }
        do { try await checkMayAsk(userID) } catch where ![.noAnswer, .tooMany].contains(error) {
            // It may know more than this device did: a request or a conversation meanwhile.
            let after = self.offer(for: userID)
            return after == .ask ? nil : after
        } catch {}
        return .ask
    }

    /// Where an offer leads; nil for a request still to be written.
    func route(to offer: DirectMessageOffer) -> Router.DirectRoute? {
        switch offer {
        case .ask: nil
        case .waiting(let sent): .sent(sent.id)
        case .answer(let request): route(toRequest: request.id)
        case .conversation(let roomID): .conversation(roomID, eventID: nil)
        }
    }

    /// Before the sheet opens: whether this person may be asked now. A request of theirs that was
    /// declined here comes back, since the answer to it is the only way.
    func checkMayAsk(_ userID: String) async throws(DirectMessagesFailure) {
        try await asked { host throws(DirectMessagesFailure) in try await host.server.checkMayAsk(userID) }
    }

    func ask(_ userID: String, text: String) async throws(DirectMessagesFailure) {
        let text = DirectMessageText.cleaned(text)
        let room = try await asked { host throws(DirectMessagesFailure) in try await host.server.ask(userID, text: text) }
        guard let host, let limits else { return }
        let now = Int(host.now().timeIntervalSince1970 * 1000)
        answer?.sent.removeAll { $0.id == room }
        answer?.sent.append(.init(id: room, to: userID, text: text, sentTS: now, lapsesTS: now + limits.lapseDays * 86_400_000))
        changed()
    }

    /// A refusal can say more than this device knows: the rooms are read again.
    private func asked<T>(_ work: (Host) async throws(DirectMessagesFailure) -> T) async throws(DirectMessagesFailure) -> T {
        guard let host else { throw .noAnswer }
        do {
            return try await work(host)
        } catch {
            switch error {
            case .answerTheirs(let room):
                if let room { takenBack.insert(room) }
                await refresh()
                publish()
            case .waiting, .conversation: await refresh()
            case .off: askedAt = nil // Off since this morning, perhaps: the next look asks.
            default: break
            }
            throw error
        }
    }

    /// The request's room is the conversation's.
    func accept(_ request: DirectMessagesAnswer.Received) async throws(DirectMessagesFailure) {
        guard let host else { throw .noAnswer }
        try await answering { () async throws(DirectMessagesFailure) -> Void in try await host.server.accept(request) }
        answer?.received.removeAll { $0.id == request.id }
        rooms.insert(request.id)
        if answer?.conversations.contains(where: { $0.roomID == request.id }) == false {
            answer?.conversations.append(.init(roomID: request.id, with: request.from, openedTS: Int(host.now().timeIntervalSince1970 * 1000), writable: true))
        }
        changed()
    }

    func withdraw(_ request: DirectMessagesAnswer.Sent) async throws(DirectMessagesFailure) {
        guard let host else { throw .noAnswer }
        try await answering { () async throws(DirectMessagesFailure) -> Void in try await host.server.withdraw(request.id) }
        answer?.sent.removeAll { $0.id == request.id }
        changed()
    }

    /// Whether others may send requests; open ones stay.
    func setReceive(_ on: Bool) async throws(DirectMessagesFailure) {
        guard let host else { throw .noAnswer }
        try await host.server.setReceive(on)
        answer?.receive = on
        publish()
    }

    /// A request that is no longer open (withdrawn or lapsed meanwhile, answered on another device)
    /// leaves the list with the next answer.
    private func answering(_ work: () async throws(DirectMessagesFailure) -> Void) async throws(DirectMessagesFailure) {
        do { try await work() } catch {
            if error == .gone { await refresh() }
            throw error
        }
    }

    /// Shown at once; the server's own rooms follow.
    private func changed() {
        // An answer already on its way may be from before this.
        answeredRevision = nil
        publish()
        Task { await refresh() }
    }

    // MARK: Asked by the rest of the app

    func isConversation(_ roomID: String) -> Bool { conversationIDs.contains(roomID) }

    func conversation(_ roomID: String) -> DirectMessagesAnswer.Conversation? { answer?.conversations.first { $0.roomID == roomID } }

    /// The conversations with one of these people.
    func conversations(with people: Set<String>) -> Set<String> {
        guard !people.isEmpty else { return [] }
        return Set((answer?.conversations ?? []).filter { people.contains($0.with) }.map(\.roomID))
    }

    /// The other one's name, also after they left; nil until known.
    func name(inConversation roomID: String) -> String? { conversation(roomID).flatMap { names[$0.with] } }

    func name(of userID: String) -> String { names[userID] ?? MentionsModel.shownID(userID) }

    // MARK: Kept

    private func keep() {
        guard let host else { return }
        Kept(answer: answer, rooms: rooms, marks: marks, unsent: unsent, names: names, yes: yes, limits: limits, askedAt: askedAt).save(userID: host.userID)
    }

    static func forget(userID: String) {
        Kept.forget(userID: userID)
        SharedStorage.conversations = []
        SharedStorage.blockedUnread = 0
    }

    /// The last answer for this account, for a start without a network. Gone at sign-out.
    struct Kept: Codable, Equatable {
        var answer: DirectMessagesAnswer?
        var rooms: Set<String> = []
        var marks = DirectMessagesMarks()
        var unsent = DirectMessagesMarks()
        var names: [String: String] = [:]
        var yes: [String: String] = [:]
        var limits: DirectMessagesAnswer.Limits?
        var askedAt: Date?

        private static func key(_ userID: String) -> String { "directMessages." + userID }

        static func load(userID: String) -> Kept {
            UserDefaults.standard.data(forKey: key(userID)).flatMap { try? JSONDecoder().decode(Kept.self, from: $0) } ?? Kept()
        }

        func save(userID: String) {
            guard let data = try? JSONEncoder().encode(self) else { return }
            UserDefaults.standard.set(data, forKey: Self.key(userID))
        }

        static func forget(userID: String) { UserDefaults.standard.removeObject(forKey: key(userID)) }
    }
}
#endif
