import Combine
import Foundation
import IBChatKit
import os

/// The model behind Stumm / Normal / Folgen (contract version 3): reads the account's push rules,
/// `de.iphoneblog.steps` and the hidden list, hands the steps to `ChatSteps.shared`, and writes
/// what the controls choose. Every read first writes the backup once and repairs what older
/// versions wrote since (StepRules.repairs); after the way back it only reads.
@MainActor
final class StepsModel {
    /// What the model needs of the session; tests give their own (StepsModelTests).
    struct Host {
        let userID: String
        /// #one's rooms, never the Blog room (`oneRooms(_:)`).
        let oneRooms: () -> [String]
        let blogRoomID: () -> String?
        /// Conversations of two (hub#234). They have their own two steps: Folgen, which is no rule at
        /// all, and Stumm, an `override` that silences being named too. Nothing else here touches them.
        var conversations: () -> Set<String> = { [] }
        /// The hidden list as last read, and a fresh read of it.
        let hidden: () -> Set<String>
        let reloadHidden: () async -> Void
    }

    private let log = Logger(subsystem: "de.iphoneblog.app", category: "steps")
    private let chatSteps: ChatSteps
    private var host: Host?
    private var watches: Set<AnyCancellable> = []
    private var rules: StepRules.Rules = [:]
    private var data = StepRules.StepsData()
    /// `rules` and `data` are the server's.
    private var hasRead = false
    private var hidden: Set<String> = []
    /// "Erwähnungen und Antworten" (NotificationPrefs): `lifted_me` exists only while it is on (C108).
    private var mentionsOn = true
    /// Called before a room or a thread leaves Stumm, and awaited before the step changes on
    /// screen: the marks send their receipts for it there (C61, the counting's
    /// `.offStumm(root:)`; `root` nil for a room). Nil until the counting is wired in.
    var beforeLeavingStumm: ((_ roomID: String, _ root: String?) async -> Void)?
    /// Reads a conversation that went to Stumm (C125), once "Rückgängig" is off the screen and the
    /// server has the step: a receipt cannot be taken back. Its dot and number go with the step, at
    /// once. If the app ends before that, the conversation stays unread on the server.
    var mutesConversation: ((_ roomID: String) async -> Void)?
    /// Writes of our own still open: a fresh read then cleans up nothing (C105), and nothing is
    /// shown from a read until the last of them is through: a read from before a choice would put
    /// the old step back on screen for a while (the refresh() at each write's end shows the
    /// server's state).
    private var writing = 0
    private var refreshing: Task<Void, Never>?
    /// One choice of a step, until its write is through.
    private final class Choice {
        /// What the screen showed before it.
        var before: ChatSteps.Settings?
        /// The next choice for the same place: it decides what the screen shows.
        var next: Choice?
    }
    /// The last choice for a place while it is open.
    private var lastChoice: [String: Choice] = [:]
    /// By room, the last choice for it or one of its threads while it is open; it ends when its write
    /// is through.
    private(set) var choosing: [String: Task<Void, Never>] = [:]
    /// A write waits for the one before it, but not for good.
    var longestWait: Duration = .seconds(30)
    /// The read after #one's rooms changed, waiting for them to settle (`roomsChanged`).
    private var roomsRead: Task<Void, Never>?
    var roomsSettle: Duration = .seconds(1)
    /// Between the first two tries of the start's read; then twice as long each time, at most 15 s.
    var firstReadPause: Duration = .seconds(1)
    /// The session's wait (`ChatSession.waitToAskAgain`); the tests have no session.
    private var waitToAskAgain: (Duration) async -> Void = { try? await Task.sleep(for: $0) }
    /// The server side, with the order that protects the account (backup first).
    private var writer: StepsWriter?

    init(steps: ChatSteps = .shared) { chatSteps = steps }

    func attach(to session: ChatSession, prefs: NotificationPrefs) {
        watches = []
        let writer = StepsWriter(api: { [weak session] method, path, body in
            guard let session else { throw URLError(.cancelled) }
            return try await session.api(method, path, body: body)
        }, userID: session.userID, hidden: .init(set: { hidden, room, root in
            await ChatThreadHidden.shared.setHidden(hidden, roomID: room, rootEventID: root)
        }), build: Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "")
        let host = Host(userID: session.userID, oneRooms: { [weak session] in session.map(Self.oneRooms) ?? [] },
                        blogRoomID: { [weak session] in session?.blogRoomID },
                        conversations: { [weak session] in session?.directMessages.conversationIDs ?? [] },
                        hidden: { ChatThreadHidden.shared.hiddenKeys },
                        reloadHidden: { await ChatThreadHidden.shared.reload() })
        // NotificationPrefs reads the rules again when they change on the server (another device,
        // the web chat, 1.1); so does this model.
        Publishers.CombineLatest(prefs.$roomModes, prefs.$followedThreads)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _, _ in self?.refresh() }
            .store(in: &watches)
        // The switch takes every `lifted_me` away or brings it back (C108).
        prefs.$mentions
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] on in
                guard let self else { return }
                let changed = mentionsOn != on
                mentionsOn = on
                if changed { refresh() }
            }
            .store(in: &watches)
        ChatThreadHidden.shared.objectWillChange
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] in self?.publish() }
            .store(in: &watches)
        // A room can arrive after the rules were read: a sign-in, a new room.
        Publishers.Merge3(session.rooms.$channelIDs.map { _ in () }, session.$oneRooms.map { _ in () }, session.$blogRoomID.map { _ in () })
            .receive(on: DispatchQueue.main)
            .compactMap { [weak session] in session.map(Self.oneRooms) }
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] _ in self?.roomsChanged() }
            .store(in: &watches)
        waitToAskAgain = { [weak session] in await session?.waitToAskAgain($0) }
        session.directMessages.$conversationIDs
            .removeDuplicates()
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in if self?.hasRead == true { self?.publish() } }
            .store(in: &watches)
        attach(host: host, writer: writer)
    }

    /// #one's rooms are others than before. `publish` gives a step only to the rooms it knows, so a
    /// new one on Folgen counted as Normal, and its news were not in "Für dich", until something
    /// else read the rules again. From the rules read last at once, then the server's, for the
    /// repairs a new room may need: one read once the rooms have settled, and never in place of
    /// one that is running (rooms come in bursts at a sign-in, and `refresh` stops a running read).
    func roomsChanged() {
        if hasRead { publish() } // Before the first read every room would count as Normal, and be kept so.
        roomsRead?.cancel()
        roomsRead = Task { [weak self, roomsSettle] in
            try? await Task.sleep(for: roomsSettle)
            guard !Task.isCancelled else { return }
            await self?.refreshing?.value
            // While a write of ours is open, its end reads.
            guard let self, !Task.isCancelled, writing == 0 else { return }
            refresh()
        }
    }

    /// The session's part without its watches; the tests' way in.
    func attach(host: Host, writer: StepsWriter) {
        self.host = host
        self.writer = writer
        hasRead = false
        chatSteps.actions = actions(chatSteps)
        // The last known steps at once, only to show (a muted room's threads must not stand in
        // "Threads" for a moment); nothing is written or repaired from them.
        if chatSteps.settings == nil, let kept = StepsKept.load(userID: host.userID) {
            chatSteps.settings = kept
        }
        refresh()
    }

    func detach() {
        watches = []
        refreshing?.cancel()
        roomsRead?.cancel()
        host = nil
        writer = nil
        choosing = [:]
        lastChoice = [:]
    }

    // MARK: Reading

    func refresh() {
        refreshing?.cancel()
        refreshing = Task { [weak self] in await self?.read() }
    }

    /// A read that was overtaken (a newer refresh, or a choice) stops at its next step: what it
    /// read is older than what the screen shows.
    private func read() async {
        guard let host, let writer else { return }
        // The rules first, then the backup question (StepsWriter: two devices).
        // The start's read is asked again until it is answered: no step can be chosen before it, and
        // one failed request pauses all of the app's own for a while (RequestPause, ios#578).
        var answer: (rules: StepRules.Rules, steps: StepRules.StepsData)?
        await AskAgain.until(first: firstReadPause, longest: .seconds(15), wait: waitToAskAgain) {
            answer = await writer.readFresh()
            return answer != nil || hasRead
        }
        guard let fresh = answer, !Task.isCancelled else { return } // C88: nothing changes
        rules = fresh.rules
        data = fresh.steps
        await host.reloadHidden()
        guard !Task.isCancelled else { return }
        hidden = host.hidden()
        hasRead = true
        await writer.lookForBackup()
        guard !Task.isCancelled else { return }
        if data.back == nil, writing == 0 {
            await repair(host, writer)
            guard !Task.isCancelled else { return }
        }
        publish()
    }

    /// Every start's repairs, after the backup (contract 4.1, 4.2).
    private func repair(_ host: Host, _ writer: StepsWriter) async {
        let change = StepRules.repairs(oneRooms: host.oneRooms(), rules: rules, hidden: hidden, steps: data,
                                       me: host.userID, mentionsOn: mentionsOn)
        let stale = StepRules.staleRooms(rules: rules, steps: data)
        if !stale.isEmpty, change.steps == nil {
            // C105: an older version set the room to something else.
            var cleaned = data
            cleaned.rooms.subtract(stale)
            if await writer.writeSteps(cleaned, rules: rules) { data = cleaned }
        }
        guard change != StepRules.Change() else { return }
        if let after = await writer.apply(change, rules: rules, steps: data) {
            data = after
            log.notice("steps: repaired \(change.requests.count, privacy: .public) rules")
        } else {
            log.error("steps: a repair failed or found no backup, again at the next read")
        }
        if let again = await writer.fetchRules() { rules = again }
        if !StepRules.repairs(oneRooms: host.oneRooms(), rules: rules, hidden: hidden, steps: data,
                              me: host.userID, mentionsOn: mentionsOn).requests.isEmpty {
            log.error("steps: the rules are still not as they should be after one repair")
        }
    }

    /// Hands the steps to the controls; not while a write of ours is open (`writing`).
    private func publish() {
        guard let host, writing == 0 else { return }
        hidden = host.hidden()
        var settings = ChatSteps.Settings(lifted: data.lifted, reportsFollowed: SharedStorage.reportsFollowed, mentionsOn: mentionsOn)
        for room in host.oneRooms() {
            let step = StepRules.room(room, rules: rules, steps: data)
            if step != .normal { settings.rooms[room] = Self.chat(step) }
        }
        for room in host.conversations() { settings.rooms[room] = StepRules.isMutedConversation(room, rules: rules) ? .muted : .followed }
        for rule in StepRules.list(rules, "underride") where StepRules.notifies(rule) {
            guard let id = StepRules.id(rule), id.hasPrefix(StepRules.threadPrefix), let key = StepRules.threadKey(of: rule) else { continue }
            settings.threads[key] = .followed
        }
        // C104: hidden wins. A lifted thread is read like any other (C111): its step is in `threads`.
        for key in hidden { settings.threads[key] = .muted }
        if chatSteps.settings != settings { chatSteps.settings = settings }
        StepsKept.save(settings, userID: host.userID)
        chatSteps.actions?.restoreEarlier = writer?.backupThere == true && data.back == nil ? { [weak self] in self?.wayBack() } : nil
    }

    // MARK: Writing

    private func actions(_ steps: ChatSteps) -> ChatSteps.Actions {
        ChatSteps.Actions(setRoom: { [weak self] room, step, isUndo in
            self?.choose((room, nil), leaving: !isUndo && self?.leavesStumm(room, nil, to: step) == true) {
                $0.setRoom(room, to: step)
            } write: { model, userID in
                await model.writeRoom(room, to: Self.step(step), userID)
            }
        }, setThread: { [weak self] room, root, step, isUndo in
            self?.choose((room, root), leaving: !isUndo && self?.leavesStumm(room, root, to: step) == true) {
                $0.setThread(roomID: room, root: root, to: step)
            } write: { model, userID in
                await model.writeThread(room, root, to: Self.step(step), userID)
            }
        }, setReportsFollowed: { on in
            SharedStorage.reportsFollowed = on
            steps.settings?.reportsFollowed = on
        }, isConversation: { [weak self] in self?.host?.conversations().contains($0) == true },
        conversationStaysMuted: { [weak self] in self?.staysMuted($0) })
    }

    private func staysMuted(_ room: String) {
        guard let writer else { return }
        Task { [weak self, writes = choosing[room]] in
            await writes?.value
            // Another account by now, or the server refused the step: nothing to read.
            guard let self, self.writer === writer, chatSteps.settings?.room(room) == .muted else { return }
            await mutesConversation?(room)
        }
    }

    /// Whether this choice takes a room, or a thread by itself, off Stumm (C61). "Rückgängig" is not
    /// asked: after it everything is as before the muting, so nothing is read (ios#673).
    private func leavesStumm(_ room: String, _ root: String?, to step: ChatStep) -> Bool {
        guard step != .muted, let settings = chatSteps.settings else { return false }
        guard let root else { return settings.room(room) == .muted }
        let now = settings.thread(roomID: room, root: root)
        return now.step == .muted && !now.throughRoom
    }

    /// A choice shows at once; a refusal puts that place's step back, and only that one (another
    /// choice may be open), and says so. One that leaves Stumm first lets the marks send their
    /// receipts (C61); if the step then fails, they stay (C97). A read under way is older than the
    /// choice and stops.
    ///
    /// The writes for a room and its threads go out one after the other, since each reads the rules
    /// before it changes them: "Rückgängig" tapped while the muting is still on its way would
    /// otherwise find nothing to undo, and the muting would have the last word.
    private func choose(_ place: (room: String, root: String?), leaving: Bool,
                        _ show: @escaping (inout ChatSteps.Settings) -> Void,
                        write: @escaping (StepsModel, String) async -> Bool) {
        guard let host, chatSteps.settings != nil else { return }
        writing += 1
        refreshing?.cancel()
        let choice = Choice(), key = place.root.map { ChatSteps.key(place.room, $0) } ?? place.room
        lastChoice[key]?.next = choice
        lastChoice[key] = choice
        let earlier = choosing[place.room], writer = writer
        let task = Task { [weak self] in
            guard let self else { return }
            if leaving, let before = self.beforeLeavingStumm { await before(place.room, place.root) }
            // Signed out while it waited or wrote: nothing of it is for the next account, whose steps
            // the read shows.
            guard self.writer === writer, var settings = self.chatSteps.settings else {
                self.writing -= 1
                return self.refresh()
            }
            choice.before = settings
            show(&settings)
            self.chatSteps.settings = settings
            if let earlier { await Self.wait(for: earlier, atMost: self.longestWait) }
            let ok = self.writer === writer ? await write(self, host.userID) : true
            self.writing -= 1
            if !ok, self.writer === writer { self.takeBack(choice, place) }
            if self.lastChoice[key] === choice { self.lastChoice[key] = nil }
            self.refresh()
        }
        choosing[place.room] = task
        Task { [weak self] in
            await task.value
            if self?.choosing[place.room] == task { self?.choosing[place.room] = nil }
        }
    }

    /// A choice the server did not take. After a newer one for the same place there is nothing to put
    /// back and nothing to say: that one shows, and should it fail too, it goes back to before both.
    private func takeBack(_ choice: Choice, _ place: (room: String, root: String?)) {
        guard let before = choice.before, var now = chatSteps.settings else { return }
        if let next = choice.next, next.before != nil {
            next.before = before
            return
        }
        Self.restore(place, from: before, into: &now)
        guard now != chatSteps.settings else { return }
        chatSteps.settings = now
        if choice.next == nil { ChatStepNotice.shared.didFail() }
    }

    /// Until the task is through, or `limit` is over.
    private static func wait(for task: Task<Void, Never>, atMost limit: Duration) async {
        let (through, end) = AsyncStream<Void>.makeStream()
        let limit = Task {
            try? await Task.sleep(for: limit)
            end.finish()
        }
        Task {
            await task.value
            end.finish()
        }
        for await _ in through {}
        limit.cancel()
    }

    /// One place's step as it was before a choice: a room with its lifted threads, or a thread.
    static func restore(_ place: (room: String, root: String?), from before: ChatSteps.Settings, into now: inout ChatSteps.Settings) {
        guard let root = place.root else {
            now.rooms[place.room] = before.rooms[place.room]
            let prefix = place.room + "|"
            now.lifted = now.lifted.filter { !$0.hasPrefix(prefix) }.union(before.lifted.filter { $0.hasPrefix(prefix) })
            return
        }
        let key = ChatSteps.key(place.room, root)
        now.threads[key] = before.threads[key]
        if before.lifted.contains(key) { now.lifted.insert(key) } else { now.lifted.remove(key) }
    }

    private func writeRoom(_ room: String, to step: StepRules.Step, _ userID: String) async -> Bool {
        let isConversation = host?.conversations().contains(room) == true
        guard let writer, let fresh = await writer.readFresh() else { return false }
        rules = fresh.rules
        data = fresh.steps
        let change = isConversation ? StepRules.writeConversation(room, muted: step == .stumm, rules: rules)
            : StepRules.writeRoom(room, to: step, rules: rules, steps: data, me: userID)
        guard let after = await writer.apply(change, rules: rules, steps: data) else { return false }
        data = after
        return true
    }

    private func writeThread(_ room: String, _ root: String, to step: StepRules.Step, _ userID: String) async -> Bool {
        guard let writer, let fresh = await writer.readFresh() else { return false }
        rules = fresh.rules
        data = fresh.steps
        let roomStep = StepRules.room(room, rules: rules, steps: data)
        // The pin that goes with Stumm is ChatSteps.choose's; this leaves the pins alone.
        let change = StepRules.writeThread(room: room, root: root, to: step, roomStep: roomStep, rules: rules, steps: data,
                                           me: userID, mentionsOn: mentionsOn)
        guard let after = await writer.apply(change, rules: rules, steps: data) else { return false }
        data = after
        return true
    }

    // MARK: The way back

    private func wayBack() {
        guard let host, let writer else { return }
        // It goes back once, for every room: not before the Blog room is known (ios#578).
        guard let blog = host.blogRoomID() else { return ChatStepNotice.shared.didFail() }
        writing += 1
        refreshing?.cancel()
        Task { [weak self] in
            let ok = await writer.wayBack(rooms: host.oneRooms() + [blog])
            guard let self else { return }
            self.writing -= 1
            if !ok { ChatStepNotice.shared.didFail() }
            self.refresh()
        }
    }

    // MARK: Helpers

    /// #one's rooms. Never the Blog room: the app writes its silent `room` rule itself, so it has
    /// no step, and its discussions would all read as Stumm through it.
    private static func oneRooms(_ session: ChatSession) -> [String] {
        oneRooms(channels: session.rooms.channelIDs, one: session.oneRooms.map(\.id), blog: session.blogRoomID)
    }

    /// The rooms that have a step: the channels and #one's children, the Blog room taken out even
    /// where it is one of them (StepsModelTests).
    static func oneRooms<C: Sequence>(channels: C, one: [String], blog: String?) -> [String] where C.Element == String {
        var rooms = Set(channels).union(one)
        if let blog { rooms.remove(blog) }
        return rooms.sorted()
    }

    static func chat(_ step: StepRules.Step) -> ChatStep {
        switch step {
        case .stumm: .muted
        case .normal: .normal
        case .folgen: .followed
        }
    }

    static func step(_ step: ChatStep) -> StepRules.Step {
        switch step {
        case .muted: .stumm
        case .normal: .normal
        case .followed: .folgen
        }
    }
}

/// The account's last known steps on this phone, only to show them at the next start until the
/// fresh read is there. Never a source for writing. Gone at sign-out (`forget`).
enum StepsKept {
    private static func key(_ userID: String) -> String { "steps.kept.\(userID)" }

    static func save(_ settings: ChatSteps.Settings, userID: String) {
        let object: [String: Any] = [
            "rooms": settings.rooms.mapValues(name),
            "threads": settings.threads.mapValues(name),
            "lifted": settings.lifted.sorted(),
            "mentionsOn": settings.mentionsOn,
        ]
        UserDefaults.standard.set(object, forKey: key(userID))
    }

    static func load(userID: String) -> ChatSteps.Settings? {
        guard let object = UserDefaults.standard.dictionary(forKey: key(userID)) else { return nil }
        let rooms = ((object["rooms"] as? [String: String]) ?? [:]).compactMapValues(step)
        let threads = ((object["threads"] as? [String: String]) ?? [:]).compactMapValues(step)
        return ChatSteps.Settings(rooms: rooms, threads: threads, lifted: Set((object["lifted"] as? [String]) ?? []),
                                  reportsFollowed: SharedStorage.reportsFollowed, mentionsOn: object["mentionsOn"] as? Bool ?? true)
    }

    static func forget(userID: String) { UserDefaults.standard.removeObject(forKey: key(userID)) }

    private static func name(_ step: ChatStep) -> String {
        switch step {
        case .muted: "muted"
        case .normal: "normal"
        case .followed: "followed"
        }
    }

    private static func step(_ name: String) -> ChatStep? {
        switch name {
        case "muted": .muted
        case "normal": .normal
        case "followed": .followed
        default: nil
        }
    }
}
