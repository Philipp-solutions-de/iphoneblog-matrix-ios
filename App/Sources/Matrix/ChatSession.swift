import Combine
import Foundation
import MatrixRustSDK
import os
import OSLog
import UIKit
import UserNotifications

/// A signed-in account: the client, its sync loop, the room list and push.
/// It is the `ChatHost` the conversation views in Vendor/ talk to.
@MainActor
final class ChatSession: ObservableObject, ChatHost {
    let client: Client
    let userID: String
    let rooms = RoomListModel()
    /// The #one episode list, one per account, from sign-in on (Thorsten, 2026-12-06): the Blog
    /// tab knows an article's episode even before #one was opened (BlogMedia).
    lazy var episodes = EpisodesModel(source: EpisodesModel.source(token: { [weak self] in
        await MainActor.run { try? self?.client.session().accessToken }
    }, refresh: self.tokenRefresh))
    let mentions = MentionsModel()
    /// "Für dich": mentions, threads you are in, rooms with news.
    let forYou = ForYouModel()
    /// Thread names (de.iphoneblog.thread.name), for the thread screen, Threads and "Für dich".
    let threadNames = ThreadNames()
    /// Threads marked "ungelesen", here or on the web (ThreadMarks).
    let threadMarks = ThreadMarks()
    /// Blog articles read here or on the web: the dots on the Blog list (ArticleReads, ios#414).
    let articleReads = ArticleReads()
    let notificationPrefs = NotificationPrefs()
    let router: Router
    /// The Blog room and whether this person may use #one-Chat; set once sync runs.
    @Published private(set) var blogRoomID: String?
    @Published private(set) var isOneMember = false

    @Published private(set) var syncState: SyncServiceState = .idle
    @Published private(set) var displayName: String?
    /// The profile picture, small, for Ich; nil without one.
    @Published private(set) var avatar: UIImage?

    /// #one-Chat's first room ("Allgemein"); the push-rule mode is read from it.
    @Published private(set) var oneChannelID: String?
    /// The #one rooms in their order, from the server's list (GET /_iphoneblog/v1/rooms,
    /// 2026-11-14_interfaces.md "The #one rooms"), else from the space #one's children.
    /// A non-member gets them locked: listed, not opened.
    @Published private(set) var oneRooms: [OneRoom] = []
    struct OneRoom: Identifiable, Equatable, Codable {
        let id: String
        var name: String
        var topic: String?
        var locked: Bool
    }
    /// The space's children in the order the space lists them (the fallback's order).
    private var spaceOrder: [String] = []
    private var oneRoomID: String?
    private var membershipWatch: AnyCancellable?
    private var membershipTimer: Task<Void, Never>?
    private var badgeWatch: AnyCancellable?
    private var oneRoomNames: AnyCancellable?
    /// Called once AuthGuard is sure the session is over (AppModel signs out).
    var onAuthLost: (() -> Void)?
    /// Checks every token error before anyone signs out (AuthGuard).
    private(set) lazy var authGuard = AuthGuard(probes: authProbes,
                                                report: { MetricsReporter.shared.breadcrumb($0) }) { [weak self] reason in
        guard let self, !self.stopped else { return }
        self.log.error("session over: \(reason, privacy: .public)")
        self.onAuthLost?()
    }
    private var membershipRetry: Task<Void, Never>?

    private var syncService: SyncService?
    private var stateHandle: TaskHandle?
    private var pushToken: Data?
    private let log = Logger(subsystem: Brand.bundleID, category: "session")

    init(client: Client, router: Router) throws {
        self.client = client
        self.router = router
        userID = try client.userId()
        AvatarStore.shared.client = client
        foregroundWatch = NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                                                 object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.iconMayHaveChanged() }
        }
        refreshWatch = NotificationCenter.default.addObserver(forName: KeychainSessionDelegate.didSave, object: nil,
                                                              queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.authGuard.noteRefresh() }
        }
    }

    private var refreshWatch: NSObjectProtocol?
    /// Removes delivered pushes this account has read (ios#417).
    private let readPushes = ReadPushSweeper()

    var roomListService: RoomListService {
        // Only read after start(); the views exist only once sync runs.
        syncService!.roomListService() // swiftlint:disable:this force_unwrapping
    }

    /// Starts sliding sync and the room list. Safe to call again after `stop()`.
    func start() async throws {
        StartTrace.mark("session start")
        if syncService == nil {
            // The send queue reports how far an upload is; the message row shows it as a bar.
            client.enableSendQueueUploadProgress(enable: true)
            // Offline mode: on a network error or a server that is down, the SDK waits and
            // reconnects by itself, with backoff, instead of stopping for good (testers: "die App
            // aktualisiert sich nicht, ich muss sie abschiessen").
            let service = try await client.syncService().withOfflineMode().finish()
            syncService = service
            stateHandle = service.state(listener: SyncStateObserver { [weak self] state in
                Task { @MainActor in self?.syncStateChanged(state) }
            })
            try await rooms.attach(to: service.roomListService())
            StartTrace.mark("sync service built")
            connectionWatch = ConnectionStatus.shared.$cameBack.dropFirst()
                .sink { [weak self] _ in Task { @MainActor in self?.restartSyncNow() } }
        }
        await syncService?.start()
        StartTrace.mark("sync started")
        // **A warm launch** shows what the phone knows at once: the rooms, membership and the
        // #one list from the last run (WarmStart), the timelines from the SDK's event cache.
        // The server's answers replace them in the background; no spinner waits for a round
        // trip (2026-11-20, docs/performance.md). A first launch, or a new account, waits.
        let warm = startedOnce ? nil : WarmStart.load(for: userID)
        startedOnce = true
        if let warm {
            apply(warm)
            StartTrace.mark("warm start applied")
        } else {
            await resolveRooms()
            StartTrace.mark("rooms resolved")
        }
        // The one receipt lookup for mentions and threads (ios#412), before anything asks it.
        attachReadState()
        // Both sets of views: "one" shows Element's, "two" ours (ChatScreens).
        for screens in ChatScreens.all { try await screens.start(host: self) }
        StartTrace.mark("chat screens ready")
        mentions.attach(to: self)
        threadNames.attach(to: self)
        threadMarks.attach(to: self)
        forYou.attach(to: self)
        notificationPrefs.attach(to: self)
        // Pushes read elsewhere leave the lock screen (ios#417).
        readPushes.attach(roomsChanged: rooms.$rooms.map { _ in () }.eraseToAnyPublisher())
        // The #one rooms, the bots, the name and the picture load beside the screens, not before
        // them: each is a round trip, and the app showed a spinner for all of them in a row,
        // about a second on a phone before #one could open a room (2026-11-20, docs/performance.md).
        Task { [weak self] in
            guard let self else { return }
            if warm != nil { await resolveRooms() }
            await loadOneRooms()
            saveWarmStart()
            StartTrace.fresh()
        }
        Task { [weak self] in
            guard let self else { return }
            await loadBots()
            displayName = try? await client.displayName()
            await loadAvatar()
        }
        log.info("sync started")
    }

    // MARK: Keeping sync alive

    private var restartTask: Task<Void, Never>?
    /// The network came back, or "Nochmal": a stopped sync starts at once, not after its backoff.
    private var connectionWatch: AnyCancellable?
    private var restartAttempt = 0
    private var inForeground = true

    /// Sync ended in an error: if the token was lost, the session ends (whoami → api(),
    /// onAuthLost); otherwise it starts again after 1, 2, 4 … 60 s with jitter, while the app is
    /// in front. A running sync resets the count.
    private func restartSyncNow() {
        guard inForeground, !stopped, syncState != .running else { return }
        restartTask?.cancel()
        restartTask = nil
        restartAttempt = 0
        Task { await syncService?.start() }
    }

    private func syncStateChanged(_ state: SyncServiceState) {
        syncState = state
        // The banner says so while the sync is stuck on the network (ConnectionStatus).
        switch state {
        case .error, .offline: ConnectionStatus.shared.syncStruggles(true)
        case .running: ConnectionStatus.shared.syncStruggles(false)
        default: break
        }
        switch state {
        case .running:
            restartAttempt = 0
            restartTask?.cancel()
        case .error, .terminated:
            // A stopped session's sync ends as .terminated: that is the end, not an outage.
            guard inForeground, !stopped, restartTask == nil || restartTask?.isCancelled == true else { return }
            let delay = min(60, pow(2, Double(restartAttempt))) * Double.random(in: 0.8...1.2)
            restartAttempt += 1
            log.info("sync stopped; restart in \(delay, format: .fixed(precision: 1)) s")
            restartTask = Task { [weak self] in
                if case .error = state { _ = try? await self?.api("GET", "/_matrix/client/v3/account/whoami") }
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.inForeground, !self.stopped else { return }
                self.restartTask = nil
                await self.syncService?.start()
            }
        default:
            break
        }
    }

    /// The app went to the background: stop syncing, as Element X does (iOS cuts the connection
    /// anyway, and a dead long-poll is what left the app without updates).
    func enterBackground() async {
        inForeground = false
        restartTask?.cancel()
        restartTask = nil
        await syncService?.stop()
    }

    /// The app is in front again: sync at once, and look at what changed meanwhile.
    func enterForeground() async {
        guard !stopped else { return }
        inForeground = true
        restartAttempt = 0
        await syncService?.start()
        mentions.reload()
        // The web may have marked a thread "ungelesen" meanwhile.
        threadMarks.reload()
    }

    /// Finds the Blog room (joining it if needed, it is open to everyone) and the #one room,
    /// whose presence among the joined rooms makes someone a member. A lapsed membership drops
    /// the room and locks #one-Chat on the next sync.
    private func resolveRooms() async {
        // The three addresses at once: one after another they cost three round trips.
        async let blogAlias = resolve(Self.alias("IPHONEBLOG_BLOG_ALIAS", Brand.blogRoomAlias))
        async let oneAlias = resolve(Self.alias("IPHONEBLOG_ONE_ALIAS", Brand.oneRoomAlias))
        async let channelAlias = resolve(Self.alias("IPHONEBLOG_CHANNEL_ALIAS", Brand.oneChannelAlias))
        if let blog = await blogAlias {
            blogRoomID = blog.roomId
            router.blogRoomID = blog.roomId
            rooms.hidden = [blog.roomId]
            // Everyone signed in reads the Blog room; it is public, so join it once.
            if (try? client.getRoom(roomId: blog.roomId)) == nil {
                _ = try? await client.joinRoomById(roomId: blog.roomId)
            }
            articleReads.attach(to: self, roomID: blog.roomId)
        } else {
            log.error("blog room alias does not resolve")
        }
        oneRoomID = await oneAlias?.roomId
        oneChannelID = await channelAlias?.roomId
        StartTrace.mark("aliases")
        await refreshMembership()
        StartTrace.mark("membership")
        // The space may not have synced yet at this first look, and the room list may then go
        // quiet: look again a few times soon, rather than waiting for the 5-minute timer.
        membershipRetry = Task { [weak self] in
            for delay in [2, 5, 10, 20, 40] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, !self.isOneMember else { return }
                await self.refreshMembership()
            }
        }
        // The bot invites and removes; every change in the room list is a moment to look again,
        // and a slow timer catches an invite that arrives while nothing else moves.
        membershipWatch = rooms.$rooms
            .debounce(for: .seconds(2), scheduler: RunLoop.main)
            .sink { [weak self] _ in Task { await self?.refreshMembership() } }
        // A #one room loaded before the sync named it gets its name once the sync has it (issue 363).
        oneRoomNames = rooms.$rooms
            .receive(on: RunLoop.main)
            .sink { [weak self] summaries in self?.nameOneRooms(from: summaries) }
        // The tab badges and each room's mention count follow the room list and @Mentions.
        badgeWatch = rooms.$rooms.combineLatest(mentions.$items, $isOneMember, forYou.$threads)
            .combineLatest(threadMarks.$marked)
            .receive(on: RunLoop.main)
            .sink { [weak self] values, marked in
                let (rooms, items, member, threads) = values
                guard let self else { return }
                let byRoom = items.filter(\.unread).reduce(into: [String: Int]()) { $0[$1.roomID, default: 0] += 1 }
                self.rooms.serverMentions = byRoom
                // Every #one room counts towards the #one-Chat badge.
                let channels = self.rooms.channelIDs
                let chat = member ? rooms.filter { channels.contains($0.id) }.reduce(0) { $0 + $1.unreadMessages } : 0
                // Für dich: unread mentions, threads with new replies, threads marked "ungelesen".
                let unread = ForYouModel.badge(mentions: items, threads: threads, marked: marked)
                if router.chatBadge != chat { router.chatBadge = chat }
                if router.forYouBadge != unread { router.forYouBadge = unread }
                self.setIconBadge(chat + unread)
            }
        membershipTimer = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(300))
                await self?.refreshMembership()
            }
        }
    }

    /// #one membership is the space #one (2026-11-14_interfaces.md, "Matrix Blog feed"): a member
    /// is joined or invited. Invites to the space and its children are accepted here, and
    /// #one-Chat lists exactly the space's children.
    func refreshMembership() async {
        guard let one = oneRoomID else {
            setMembership(false, channels: [])
            return
        }
        // Right after a sign-in the space has often not synced yet: the server says whether we
        // are in it, so a member is not shown the guests' screens for the first minute (a chat
        // link opened at sign-in showed a Blog reply's discussion without the reply).
        let membership: Membership
        if let space = try? client.getRoom(roomId: one) {
            membership = space.membership()
        } else if await isJoinedOnServer(one) {
            membership = .joined
        } else {
            setMembership(false, channels: [])
            return
        }
        switch membership {
        case .invited:
            _ = try? await client.joinRoomById(roomId: one)
        case .joined:
            break
        default:
            setMembership(false, channels: [])
            return
        }
        // A space with no rooms (the test chat's #one, issue 253) let the listing hang, and the
        // membership never landed: the hub stayed empty. Joined to the space is a member, so after
        // 15 s the listing counts as empty and the membership goes through.
        let listing = Task { [client] () -> [String] in
            var order: [String] = []
            if let list = try? await client.spaceService().spaceRoomList(spaceId: one) {
                try? await list.paginate()
                for child in await list.rooms() {
                    order.append(child.roomId)
                    if child.state == .invited || child.state == nil {
                        _ = try? await client.joinRoomById(roomId: child.roomId)
                    }
                }
            }
            return order
        }
        let order = await Self.value(of: listing, within: .seconds(15)) ?? []
        if order.isEmpty { log.notice("space #one lists no rooms; member all the same") }
        spaceOrder = order
        setMembership(true, channels: Set(order))
    }

    /// The task's result, or nil when it takes longer than `limit`; the task runs on regardless.
    /// A listing that never returns must not hold up what waits on it (issue 253).
    nonisolated static func value<T: Sendable>(of task: Task<T, Never>, within limit: Duration) async -> T? {
        let resumed = OSAllocatedUnfairLock(initialState: false)
        return await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let finish: @Sendable (T?) -> Void = { value in
                let first = resumed.withLock { done -> Bool in
                    defer { done = true }
                    return !done
                }
                if first { continuation.resume(returning: value) }
            }
            Task { finish(await task.value) }
            Task { try? await Task.sleep(for: limit); finish(nil) }
        }
    }

    /// Whether the server has this account joined to a room the store does not know yet.
    private func isJoinedOnServer(_ roomID: String) async -> Bool {
        guard let data = try? await api("GET", "/_matrix/client/v3/joined_rooms"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rooms = json["joined_rooms"] as? [String] else { return false }
        return rooms.contains(roomID)
    }

    /// Whether the #one tab must ask for its rooms again: a list that came back empty (an access
    /// outage on the server, issue 253) is never right, since non-members get the rooms locked.
    static func oneRoomsNeedReload(_ rooms: [OneRoom]) -> Bool { rooms.isEmpty }

    /// Loads the #one rooms again when the list is empty: when the tab appears and when the app
    /// returns to the front. Access that comes back on the server changes neither the membership
    /// nor the connection, the two other triggers, so without this the hub stayed empty until a
    /// restart (issue 253).
    func reloadOneRoomsIfEmpty() async {
        guard Self.oneRoomsNeedReload(oneRooms) else { return }
        await loadOneRooms()
    }

    /// Fetches the #one room list (names, order, locked for non-members); without the server's
    /// endpoint (the test server), the space's children as the joined rooms name them.
    func loadOneRooms() async {
        // Start-up and the #one tab both ask. A load that is already running may have begun
        // before resolveRooms() refreshed the space's order (a warm start: the tab asks first,
        // with the stored order); joining it would keep a room added meanwhile out of the
        // chips. So the second asker waits for it and then loads once more; any further
        // askers join that second load.
        if let running = oneRoomsLoad {
            oneRoomsAgain = true
            await running.value
            if let next = oneRoomsLoad, next != running { return await next.value }
            guard oneRoomsAgain else { return }
        }
        oneRoomsAgain = false
        let load = Task { await fetchOneRooms() }
        oneRoomsLoad = load
        await load.value
        if oneRoomsLoad == load { oneRoomsLoad = nil }
    }

    private var oneRoomsLoad: Task<Void, Never>?
    /// Someone asked while a load was running: load again once it is done.
    private var oneRoomsAgain = false

    private func fetchOneRooms() async {
        StartTrace.mark("one rooms: load")
        defer { StartTrace.mark("one rooms: loaded \(oneRooms.count)") }
        struct Response: Decodable {
            struct Room: Decodable {
                let room_id: String // swiftlint:disable:this identifier_name
                // Rooms come from the space #one since 2026-11-20; one made in Element may have
                // no name (the server sends "") and no alias (the app never reads alias).
                let name: String?
                let topic: String?
                let locked: Bool?
            }
            let rooms: [Room]
        }
        if let data = try? await api("GET", "/_iphoneblog/v1/rooms"),
           let response = try? JSONDecoder().decode(Response.self, from: data) {
            let list = response.rooms.map { room in
                let shown = Self.oneRoomName(id: room.room_id, candidates: [
                    room.name, (try? client.getRoom(roomId: room.room_id))?.displayName(),
                ], stored: stored(room.room_id))
                return OneRoom(id: room.room_id, name: shown, topic: room.topic.flatMap { $0.isEmpty ? nil : $0 },
                               locked: room.locked ?? !isOneMember)
            }
            if list != oneRooms { oneRooms = list }
            return
        }
        let ids = spaceOrder.isEmpty ? rooms.channelIDs.sorted() : spaceOrder
        let list = ids.map { id in
            OneRoom(id: id, name: Self.oneRoomName(id: id, candidates: [
                rooms.rooms.first { $0.id == id }?.name, (try? client.getRoom(roomId: id))?.displayName(),
            ], stored: stored(id)), topic: nil, locked: !isOneMember)
        }
        if list != oneRooms { oneRooms = list }
        // The endpoint failed (no network, a timeout, a server error): ask it once more a little
        // later, for the topics and the order it gives (issue 363). The sync names rooms meanwhile.
        if !oneRoomsRetried {
            oneRoomsRetried = true
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(30))
                guard let self, !self.stopped else { return }
                await self.loadOneRooms()
            }
        }
    }

    /// One later try of the rooms endpoint per session after it failed (issue 363).
    private var oneRoomsRetried = false

    /// Shown for a #one room whose name nobody knows yet, until the sync names it (issue 363).
    static let unnamedOneRoom = "…"

    /// Whether a name can stand on a room pill: not empty, not the placeholder, and never a
    /// room ID, which some fallbacks (the SDK, the room list) give for a room not yet named.
    static func isReadableRoomName(_ name: String?, id: String) -> Bool {
        guard let name = name?.trimmingCharacters(in: .whitespacesAndNewlines), !name.isEmpty else { return false }
        return name != id && !name.hasPrefix("!") && !name.hasPrefix("#!") && name != unnamedOneRoom
    }

    /// The name a #one room shows (issue 363): the first readable candidate, in order, else the
    /// name it had before (this launch or the last one), else the placeholder. Never its ID.
    static func oneRoomName(id: String, candidates: [String?], stored: String?) -> String {
        if let name = candidates.first(where: { isReadableRoomName($0, id: id) }) ?? nil { return name }
        if isReadableRoomName(stored, id: id), let stored { return stored }
        return unnamedOneRoom
    }

    /// The rooms with names the sync has given since (issue 363): a room still without a readable
    /// name takes the room list's once it is one. The rest stay as they are.
    static func named(_ list: [OneRoom], from summaries: [RoomSummary]) -> [OneRoom] {
        list.map { room in
            guard !isReadableRoomName(room.name, id: room.id),
                  let name = summaries.first(where: { $0.id == room.id })?.name,
                  isReadableRoomName(name, id: room.id) else { return room }
            var room = room
            room.name = name
            return room
        }
    }

    /// The name a room had in the list before this load, if any.
    private func stored(_ id: String) -> String? {
        oneRooms.first { $0.id == id }?.name
    }

    /// Puts the sync's names on rooms that have none yet, and keeps them for the next launch.
    private func nameOneRooms(from summaries: [RoomSummary]) {
        let list = Self.named(oneRooms, from: summaries)
        guard list != oneRooms else { return }
        oneRooms = list
        saveWarmStart()
    }

    private func setMembership(_ member: Bool, channels: Set<String>) {
        // The channel alias may not resolve (an older server); then the space's first child.
        if oneChannelID == nil || !(channels.isEmpty || channels.contains(oneChannelID!)) { // swiftlint:disable:this force_unwrapping
            if let first = channels.sorted().first { oneChannelID = first }
        }
        if member != isOneMember { isOneMember = member }
        if router.isMember != member { router.isMember = member }
        if rooms.channelIDs != channels { rooms.channelIDs = channels }
    }

    /// The last run's rooms and membership, for a warm launch (WarmStart).
    private var startedOnce = false

    private func apply(_ warm: WarmStart) {
        if let blog = warm.blogRoomID {
            blogRoomID = blog
            router.blogRoomID = blog
            rooms.hidden = [blog]
        }
        oneRoomID = warm.oneRoomID
        oneChannelID = warm.oneChannelID
        spaceOrder = warm.spaceOrder
        setMembership(warm.isMember, channels: Set(warm.channels))
        // A list kept by an earlier build may hold a room ID as a name (issue 363).
        let kept = warm.oneRooms.map { room in
            var room = room
            room.name = Self.oneRoomName(id: room.id, candidates: [room.name], stored: nil)
            return room
        }
        if kept != oneRooms { oneRooms = kept }
    }

    /// Kept after every fresh look at the server, so the next launch starts from it.
    private func saveWarmStart() {
        WarmStart(blogRoomID: blogRoomID, oneRoomID: oneRoomID, oneChannelID: oneChannelID, isMember: isOneMember,
                  channels: rooms.channelIDs.sorted(), spaceOrder: spaceOrder, oneRooms: oneRooms).save(for: userID)
        // The share extension's room picker: the #one rooms this member writes in.
        ShareTargets(userID: userID,
                     rooms: ShareTargets.rooms(from: oneRooms.map { ($0.id, $0.name, $0.locked) },
                                               joined: isOneMember ? rooms.channelIDs : [],
                                               textOnly: Set([blogRoomID].compactMap { $0 }))).save()
    }

    /// Resolves an alias of this account's own server. Another server's alias would send the
    /// homeserver over federation, which can take minutes to give up; the app has none.
    private func resolve(_ alias: String) async -> ResolvedRoomAlias? {
        guard alias.split(separator: ":").last == userID.split(separator: ":").last else {
            log.error("alias \(alias, privacy: .public) is not on this server")
            return nil
        }
        return try? await client.resolveRoomAlias(roomAlias: alias)
    }

    /// Room aliases from brand.env; debug runs against a test server may name others.
    private static func alias(_ key: String, _ fallback: String) -> String {
        #if DEBUG
        if let value = ProcessInfo.processInfo.environment[key], !value.isEmpty { return value }
        #endif
        return fallback
    }

    deinit {
        membershipTimer?.cancel()
        membershipRetry?.cancel()
    }

    /// Set by `stop()`: the session is over on this device. Its calls fail at once instead of
    /// sending a revoked token to the server, and its AuthGuard no longer reports anything.
    private(set) var stopped = false

    func stop() async {
        stopped = true
        readPushes.detach()
        articleReads.stop()
        authGuard.cancel()
        restartTask?.cancel()
        await syncService?.stop()
    }

    // MARK: - ChatHost

    func openThread(roomID: String, rootEventID: String) {
        router.openThread(roomID: roomID, rootEventID: rootEventID)
    }

    func openUser(userID: String) {
        router.profile = Router.Person(userID: userID, shareNow: false)
    }

    func shareContact(userID: String) {
        guard router.isMember, ContactShare.canShare(with: userID, me: self.userID) else { return }
        router.profile = Router.Person(userID: userID, shareNow: true)
    }

    func openRoom(roomID: String) {
        router.openRoom(roomID)
    }

    func openURL(_ url: URL) {
        if let user = ChatLink.userID(url) {
            openUser(userID: user)
            return
        }
        if let link = ChatLink.parse(url) {
            Task { await open(link) }
            return
        }
        router.openExternal(url)
    }

    /// A chat link: a thread reply opens its thread, any other message its room, scrolled to and
    /// highlighted; a room link the room. The link names no thread, so the event says (as the
    /// web chat does). A thread opens on the linked reply; a Blog thread in the Blog tab.
    func open(_ link: ChatLink) async {
        let roomID: String
        if link.room.hasPrefix("#") {
            guard let resolved = await resolve(link.room) else {
                router.notice = "Diesen Raum gibt es nicht, oder du kannst ihn nicht öffnen."
                return
            }
            roomID = resolved.roomId
        } else {
            roomID = link.room
        }
        let isBlog = roomID == blogRoomID
        let isJoined = (try? client.getRoom(roomId: roomID))?.membership() == .joined
        // The event is read only in a room the reader is in; elsewhere the server refuses anyway.
        let relation: String?? = if let eventID = link.eventID, isJoined || isBlog {
            await threadRelation(of: eventID, in: roomID)
        } else {
            nil
        }
        switch ChatLinkTarget.decide(roomID: roomID, eventID: link.eventID, isJoined: isJoined, isBlog: isBlog,
                                     relation: relation) {
        case .noAccess:
            router.notice = "Diesen Raum kannst du nicht öffnen. Vielleicht bist du dort nicht Mitglied."
        case .room(let roomID):
            router.openRoom(roomID)
        case .message(let roomID, let eventID):
            router.openMessage(roomID: roomID, eventID: eventID)
        case .thread(let roomID, let root, let eventID):
            // The thread opens on the linked reply, not where the reader stopped.
            if !router.isOnScreen(roomID: roomID, threadRootEventID: root) {
                ChatScreens.provider(for: router.chatTab()).focus(roomID: roomID, threadRootEventID: root, eventID: eventID)
            }
            router.openThread(roomID: roomID, rootEventID: root)
        case .discussion(let root):
            // Router.openThread shows a Blog-room thread as the article's discussion.
            router.openThread(roomID: roomID, rootEventID: root)
        }
    }

    /// The thread an event replies in, from the event itself (GET /rooms/{id}/event/{id}).
    /// The root of the thread `eventID` is a reply in, from its m.thread relation; nil for an
    /// event in no thread (a root among them) and when the event cannot be fetched.
    func threadRoot(of eventID: String, in roomID: String) async -> String? {
        guard case .some(.some(let root)) = await threadRelation(of: eventID, in: roomID) else { return nil }
        return root
    }

    /// nil: the server could not be asked. .some(nil): the event is in no thread. .some(root):
    /// a reply in the thread of `root`.
    func threadRelation(of eventID: String, in roomID: String) async -> String?? {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))
        guard let room = roomID.addingPercentEncoding(withAllowedCharacters: allowed),
              let event = eventID.addingPercentEncoding(withAllowedCharacters: allowed),
              let data = try? await api("GET", "/_matrix/client/v3/rooms/\(room)/event/\(event)"),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        guard let relates = (json["content"] as? [String: Any])?["m.relates_to"] as? [String: Any],
              relates["rel_type"] as? String == "m.thread" else { return .some(nil) }
        return .some(relates["event_id"] as? String)
    }

    func isOnScreen(roomID: String, threadRootEventID: String?) -> Bool {
        router.isOnScreen(roomID: roomID, threadRootEventID: threadRootEventID)
    }

    func didSee(roomID: String, threadRootEventID: String?, eventID: String, isPrivate: Bool) {
        if threadRootEventID == nil {
            Task { await catchUpUnthreadedReceipt(roomID: roomID, eventID: eventID, isPrivate: isPrivate) }
        }
    }

    // MARK: The app icon's badge

    /// The app icon's number follows the tab badges while the app runs. A push sets it to the
    /// server's unread count, and the app never set it back: with everything read, the icon
    /// kept its "1" (Thorsten, #bugs 2026-12-02, "In the App all is read."). Zero clears it.
    private func setIconBadge(_ count: Int) {
        writeIconBadge(iconBadge.update(count))
    }

    /// Back in front: a push may have set the icon while the app was away, so the app's count
    /// goes on it again, even when that count has not changed (ios#366).
    private func iconMayHaveChanged() {
        writeIconBadge(iconBadge.iconMayHaveChanged())
    }

    private func writeIconBadge(_ count: Int?) {
        guard let count else { return }
        Task { try? await UNUserNotificationCenter.current().setBadgeCount(count) }
    }

    /// What the app last wrote on the icon, and its own count (IconBadge).
    private var iconBadge = IconBadge()
    private var foregroundWatch: NSObjectProtocol?

    // MARK: GIFs aus dem Chat

    /// #one rooms and their threads, for #one members; never the Blog room (gif-library.md).
    func offersGIFs(roomID: String) -> Bool {
        isOneMember && roomID != blogRoomID && oneRooms.contains { $0.id == roomID }
    }

    /// The Blog room's discussions take text only, for everyone (#bugs, 2026-12-07).
    func isTextOnly(roomID: String) -> Bool {
        roomID == blogRoomID
    }

    /// The Blog room's threads are the article discussions (#236).
    func isDiscussionRoom(roomID: String) -> Bool {
        roomID == blogRoomID
    }

    /// Who replied in a discussion, from the server's thread relations (complete, unlike the
    /// loaded timeline); the bot's start post and deleted replies do not count, as on the web
    /// (chat-web#79). A few pages at most.
    func discussionParticipants(roomID: String, rootEventID: String) async -> Set<String> {
        let allowed = CharacterSet.urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#&=+"))
        guard let room = roomID.addingPercentEncoding(withAllowedCharacters: allowed),
              let root = rootEventID.addingPercentEncoding(withAllowedCharacters: allowed) else { return [] }
        var senders = Set<String>()
        var from: String?
        for _ in 0..<10 {
            var path = "/_matrix/client/v1/rooms/\(room)/relations/\(root)/m.thread?limit=100"
            if let from, let token = from.addingPercentEncoding(withAllowedCharacters: allowed) { path += "&from=\(token)" }
            guard let data = try? await api("GET", path) else { break }
            let page = Self.threadSenders(data)
            senders.formUnion(page.senders)
            guard let next = page.next else { break }
            from = next
        }
        return senders
    }

    /// The senders of the messages in a page of `GET /rooms/{room}/relations/{root}/m.thread`
    /// (`chunk`; m.room.message only, deleted replies left out), and the page after it (`next_batch`).
    nonisolated static func threadSenders(_ data: Data) -> (senders: Set<String>, next: String?) {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return ([], nil) }
        let chunk = json["chunk"] as? [[String: Any]] ?? []
        let senders = chunk.compactMap { event -> String? in
            let unsigned = event["unsigned"] as? [String: Any]
            let content = event["content"] as? [String: Any]
            guard event["type"] as? String == "m.room.message", unsigned?["redacted_because"] == nil,
                  content.map({ !$0.isEmpty }) ?? true else { return nil }
            return event["sender"] as? String
        }
        return (Set(senders), json["next_batch"] as? String)
    }

    func pickGIF(roomID: String, send: @escaping @MainActor (_ mxc: String, _ width: Int?, _ height: Int?, _ size: Int?) -> Void) {
        router.gifPick = GIFPickRequest(roomID: roomID) { gif in send(gif.mxc, gif.width, gif.height, gif.size) }
    }

    func gifNeedsTags(sha256: String) async -> Bool {
        guard isOneMember else { return false }
        return (try? await GIFLibraryAPI(session: self).lookup(sha256: sha256).needsTag) ?? false
    }

    func tagGIF(sha256: String, tags: [String]) async {
        _ = try? await GIFLibraryAPI(session: self).addTags(tags, to: sha256)
    }

    func parseGIFTags(_ text: String) -> (tags: [String], problem: String?) {
        switch GIFTags.parse(text) {
        case .success(let tags): (tags, nil)
        case .failure(.badTag(let why)): ([], why)
        case .failure: ([], "Die Schlagworte stimmen nicht.")
        }
    }

    func showMessage(_ text: String) {
        router.notice = text
    }

    // MARK: - Bots

    /// The accounts the chat server lists as bots (GET /_iphoneblog/v1/bots): marked "Bot" in the
    /// timeline. Debug runs against a test server may name them (IPHONEBLOG_BOTS).
    func loadBots() async {
        #if DEBUG
        if let list = ProcessInfo.processInfo.environment["IPHONEBLOG_BOTS"], !list.isEmpty {
            let bots = Set(list.split(separator: ",").map(String.init))
            for screens in ChatScreens.all { screens.setBots(bots) }
            SharedStorage.bots = bots
            return
        }
        #endif
        let base = client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/_iphoneblog/v1/bots"),
              let (data, response) = try? await URLSession.shared.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let bots = json["bots"] as? [String] else { return }
        for screens in ChatScreens.all { screens.setBots(Set(bots)) }
        SharedStorage.bots = Set(bots)
    }

    // MARK: - Push

    /// Registers this device with our Sygnal. Called with the APNs token after sign-in and
    /// whenever iOS hands out a new token.
    func registerPusher(token: Data) async {
        pushToken = token
        let identifiers = PusherIdentifiers(pushkey: token.base64EncodedString(), appId: Brand.pusherAppID)
        // Sygnal sends only the event and room id; the notification extension fetches the
        // message and writes the text. mutable-content wakes the extension. The category gives
        // the push its buttons (PushActions) even when the extension cannot run.
        let payload = #"{"aps":{"mutable-content":1,"category":"message","alert":{"loc-key":"Notification","loc-args":[]}}}"#
        do {
            try await client.setPusher(identifiers: identifiers,
                                       kind: .http(data: HttpPusherData(url: Brand.pushGatewayURL,
                                                                        format: .eventIdOnly,
                                                                        defaultPayload: payload)),
                                       appDisplayName: Brand.appName,
                                       deviceDisplayName: UIDevice.current.name,
                                       profileTag: nil,
                                       lang: Locale.preferredLanguages.first ?? "de",
                                       append: false)
            log.info("pusher registered")
        } catch {
            log.error("pusher registration failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Removes this device's pusher, before signing out.
    func unregisterPusher() async {
        guard let pushToken else { return }
        let identifiers = PusherIdentifiers(pushkey: pushToken.base64EncodedString(), appId: Brand.pusherAppID)
        try? await client.deletePusher(identifiers: identifiers)
    }

    /// A client-server API call the SDK has no method for, with this session's token.
    /// After a 5xx answer or a network error the app's own calls hold back, 1 s doubling to 60 s
    /// with jitter, so a restarting server is not hit by every model at once (68 calls in one
    /// minute during a Synapse restart).
    private var apiPausedUntil = Date.distantPast
    private var apiFailures = 0

    func api(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        if stopped { throw URLError(.cancelled) }
        if Date() < apiPausedUntil { throw URLError(.cannotConnectToHost) }
        do {
            let data: Data
            let sent = Date()
            do {
                data = try await apiCall(method, path, body: body)
            } catch TokenRefused.unknownToken {
                // Our calls take the token as it is; the SDK refreshes it. Check, then once more.
                guard await authGuard.confirmValid(path: path, requestSent: sent) else { throw URLError(.userAuthenticationRequired) }
                data = try await apiCall(method, path, body: body)
            }
            apiFailures = 0
            return data
        } catch let error as URLError where Self.countsAsOutage(error.code, status: lastStatus) {
            apiFailures += 1
            apiPausedUntil = Date().addingTimeInterval(min(60, pow(2, Double(apiFailures - 1))) * Double.random(in: 0.8...1.2))
            throw error
        }
    }

    private var lastStatus = 0
    /// The HTTP status of the last `api` call, so a caller can tell 403 from 429 (GIFLibraryAPI).
    var lastAPIStatus: Int { lastStatus }

    /// What pauses our calls (the backoff): the server or the network failing, not a request
    /// the app itself cancelled (search cancels one per keystroke: "Comics" typed letter by
    /// letter paused every call for up to a minute, "Die Suche ist gerade nicht erreichbar"),
    /// not a token check, and not a 4xx answer.
    nonisolated static func countsAsOutage(_ code: URLError.Code, status: Int) -> Bool {
        switch code {
        case .cancelled, .userAuthenticationRequired: return false
        case .badServerResponse: return status >= 500
        default: return true
        }
    }

    private enum TokenRefused: Error { case unknownToken }

    // MARK: Fresh tokens for our own routes (#328)

    private var refreshing: Task<Void, Never>?

    /// A fresh access token after one of our own routes refused `refused`: the SDK refreshes it
    /// on one of its own requests (the user directory, as AuthGuard's probe). Callers at the same
    /// time share that request. Nil when no new token came.
    func refreshedToken(after refused: String) async -> String? {
        if let now = try? client.session().accessToken, now != refused { return now }
        if refreshing == nil {
            refreshing = Task { [client, userID] in
                _ = try? await client.searchUsers(searchTerm: MentionsModel.localpart(userID), limit: 1)
            }
        }
        await refreshing?.value
        refreshing = nil
        guard let now = try? client.session().accessToken, now != refused else { return nil }
        return now
    }

    /// `refreshedToken(after:)` for the sources that run off the main actor.
    nonisolated var tokenRefresh: TokenRetry.Refresh {
        { [weak self] refused in await self?.refreshedToken(after: refused) }
    }

    /// What AuthGuard asks: one SDK request that refreshes the token when due (the user
    /// directory needs a token), whoami with the token as it is now, and whether MAS answers.
    private var authProbes: AuthGuard.Probes {
        AuthGuard.Probes(
            sdkRequest: { [client, userID] in
                do {
                    _ = try await client.searchUsers(searchTerm: MentionsModel.localpart(userID), limit: 1)
                    return nil
                } catch {
                    return String(describing: error)
                }
            },
            whoami: { [client] in
                let base = client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
                guard let url = URL(string: base + "/_matrix/client/v3/account/whoami"),
                      let token = try? client.session().accessToken else { return nil }
                var request = URLRequest(url: url, timeoutInterval: 15)
                request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
                guard let (data, response) = try? await URLSession.shared.data(for: request),
                      let status = (response as? HTTPURLResponse)?.statusCode else { return nil }
                return (status, data)
            },
            issuerUp: {
                let issuer = Brand.oauthIssuerURL.hasSuffix("/") ? Brand.oauthIssuerURL : Brand.oauthIssuerURL + "/"
                guard let url = URL(string: issuer + ".well-known/openid-configuration") else { return false }
                let request = URLRequest(url: url, timeoutInterval: 15)
                guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
                return (response as? HTTPURLResponse)?.statusCode == 200
            })
    }

    /// One call to our own endpoints, with the HTTP status for the caller to read (no backoff):
    /// "Kontaktdaten an <Name> senden" tells each refusal apart.
    func call(_ method: String, _ path: String, body: Data? = nil) async throws -> (Data, Int) {
        if stopped { throw URLError(.cancelled) }
        let sent = Date()
        let answer = try await callOnce(method, path, body: body)
        // A stale token: AuthGuard checks (the SDK refreshes), then one more try (as api()).
        guard answer.1 == 401, String(data: answer.0.prefix(300), encoding: .utf8)?.contains("M_UNKNOWN_TOKEN") == true,
              await authGuard.confirmValid(path: path, requestSent: sent) else { return answer }
        return try await callOnce(method, path, body: body)
    }

    private func callOnce(_ method: String, _ path: String, body: Data?) async throws -> (Data, Int) {
        let base = client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(try client.session().accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private func apiCall(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        let base = client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + path) else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(try client.session().accessToken)", forHTTPHeaderField: "Authorization")
        if let body {
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await URLSession.shared.data(for: request)
        lastStatus = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            if (response as? HTTPURLResponse)?.statusCode == 401,
               String(data: data.prefix(300), encoding: .utf8)?.contains("M_UNKNOWN_TOKEN") == true {
                throw TokenRefused.unknownToken
            }
            throw URLError(.badServerResponse)
        }
        return data
    }

    // MARK: Profile picture

    /// The picture behind the account's avatar URL, as a thumbnail.
    func loadAvatar() async {
        guard let url = try? await client.avatarUrl(), let source = try? MediaSource.fromUrl(url: url),
              let data = try? await client.getMediaThumbnail(mediaSource: source, width: 240, height: 240) else {
            avatar = nil
            return
        }
        avatar = UIImage(data: data)
    }

    /// Sets the profile picture from the placed square (AvatarCrop): the JPEG goes to the media
    /// store with its progress reported, then the profile points at it. The display name stays
    /// the blog's; only the picture is the person's own choice.
    func setAvatar(jpeg: Data, image: UIImage, progress: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        #if DEBUG
        // UI tests see the progress on a local server that takes 50 KB at once.
        if let delay = ProcessInfo.processInfo.environment["IPHONEBLOG_AVATAR_UPLOAD_DELAY"].flatMap(Double.init) {
            progress(0)
            try await Task.sleep(for: .seconds(delay))
        }
        #endif
        let base = client.homeserver().trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let url = URL(string: base + "/_matrix/media/v3/upload?filename=avatar.jpg") else { throw URLError(.badURL) }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.setValue("Bearer \(try client.session().accessToken)", forHTTPHeaderField: "Authorization")
        request.setValue("image/jpeg", forHTTPHeaderField: "Content-Type")
        let (data, response) = try await URLSession.shared.upload(for: request, from: jpeg, delegate: UploadProgress(progress))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let uri = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["content_uri"] as? String else {
            throw URLError(.badServerResponse)
        }
        let user = userID.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/?#"))) ?? userID
        _ = try await api("PUT", "/_matrix/client/v3/profile/\(user)/avatar_url",
                          body: JSONSerialization.data(withJSONObject: ["avatar_url": uri]))
        progress(1)
        avatar = image
    }

    func removeAvatar() async throws {
        try await client.removeAvatar()
        avatar = nil
    }

    /// The account page on the sign-in service (name, password, devices).
    func accountURL() async -> URL? {
        guard let string = try? await client.accountUrl(action: nil) else { return nil }
        return URL(string: string)
    }
}

private final class SyncStateObserver: SyncServiceStateObserver, @unchecked Sendable {
    let onChange: (SyncServiceState) -> Void
    init(_ onChange: @escaping (SyncServiceState) -> Void) { self.onChange = onChange }
    func onUpdate(state: SyncServiceState) { onChange(state) }
}

/// Reports how much of an upload has gone out, on the main actor.
private final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let report: @MainActor @Sendable (Double) -> Void
    init(_ report: @escaping @MainActor @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let share = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        Task { @MainActor in report(min(0.99, share)) }
    }
}

/// What a warm launch shows before the server answers: the last run's room IDs, #one
/// membership and the #one list, per account in UserDefaults. Room IDs and names only, nothing
/// personal (the privacy rule: no personal data kept beyond email, nickname and pictures).
struct WarmStart: Codable, Equatable {
    var blogRoomID: String?
    var oneRoomID: String?
    var oneChannelID: String?
    var isMember: Bool
    var channels: [String]
    var spaceOrder: [String]
    var oneRooms: [ChatSession.OneRoom]

    private static func key(_ userID: String) -> String { "warmStart." + userID }

    static func load(for userID: String) -> WarmStart? {
        guard let data = UserDefaults.standard.data(forKey: key(userID)) else { return nil }
        return try? JSONDecoder().decode(WarmStart.self, from: data)
    }

    func save(for userID: String) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        UserDefaults.standard.set(data, forKey: Self.key(userID))
    }

    static func forget(for userID: String) {
        UserDefaults.standard.removeObject(forKey: key(userID))
        // Signed out: the share extension offers no rooms either.
        ShareTargets.forget()
    }
}

