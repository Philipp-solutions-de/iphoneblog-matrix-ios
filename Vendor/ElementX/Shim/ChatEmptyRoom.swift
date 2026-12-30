//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **A room that shows no message says so** (hub#251). A member saw white rooms: no message, no loading
// sign, no word. Whatever the reason, once a room in front has rested for five seconds without a loading
// sign and no message is drawn, it says that no messages are shown and offers "Neu laden". A room nobody
// has written in says "Noch keine Nachrichten".
//
// The app repairs nothing by itself: that would hide the fault. `ChatDisplayLog` keeps how the list stood
// before "Neu laden", and what helped.

import Combine
import MatrixRustSDK
import SwiftUI
import UIKit

public nonisolated enum ChatEmptyRoom {
    /// So long the list has to rest, without a loading sign.
    public static let quiet = Duration.seconds(5)

    /// What one look at a room finds.
    public nonisolated struct Look: Equatable, Sendable {
        /// The room is what the reader sees, and the app is active.
        public var isInFront = true
        /// A finger is on the list, or it glides.
        public var isMoving = false
        /// The sign in the middle, or the row above the oldest message.
        public var showsLoading = false
        /// The keyboard leaves no room for a message.
        public var isCovered = false
        /// Something of a message can be seen.
        public var showsMessage = false
        /// The messages the list holds, seen or not.
        public var messages = 0
        public var isLive = true
        public var startReached = false
        /// The device knows of a message in this room, from the marks or from the room list.
        public var knowsMessage = false

        public init() {}
    }

    public nonisolated enum Verdict: Equatable, Sendable {
        case showsMessages
        /// Nothing can be said yet: look again.
        case notYet
        /// Nobody has written here.
        case isEmpty
        case showsNothing
    }

    public static func verdict(_ look: Look) -> Verdict {
        guard look.isInFront, !look.isMoving else { return .notYet }
        if look.showsMessage { return .showsMessages }
        guard !look.showsLoading, !look.isCovered else { return .notYet }
        return look.messages == 0 && look.isLive && look.startReached && !look.knowsMessage ? .isEmpty : .showsNothing
    }
}

/// What the open rooms say in place of their messages.
@MainActor
final class ChatEmptyRooms: ObservableObject {
    enum Notice: Equatable { case isEmpty, showsNothing, isReloading }

    static let shared = ChatEmptyRooms()
    @Published fileprivate(set) var notices: [String: Notice] = [:]
    fileprivate var watches: [String: () -> ChatEmptyRoomWatch?] = [:]
    /// Where the notice stands in the window: it is no message.
    fileprivate var places: [String: CGRect] = [:]
    /// The rooms whose own timeline holds the newest message and does not show it: `focusOnEvent` builds
    /// another around it, although this one has it.
    fileprivate(set) var needsAnotherTimeline: Set<String> = []

    func reload(_ roomID: String) {
        guard let watch = watches[roomID]?() else { return }
        Task { await watch.reload() }
    }
}

/// Looks at one room's list. `ChatVisit` holds it and tells it when something happened.
@MainActor
final class ChatEmptyRoomWatch {
    private weak var tableView: UITableView?
    private weak var controller: TimelineTableViewController?
    private let coordinator: TimelineViewRepresentable.Coordinator
    private let item: @MainActor (IndexPath) -> RoomTimelineItemViewState?
    private let bars: @MainActor () -> (top: CGFloat, bottom: CGFloat)
    private let log: ChatDisplayLog
    private let quiet: Duration

    private var watching: Task<Void, Never>?
    private var restsSince = ContinuousClock.now
    private var moving: AnyCancellable?
    /// The picture of the screen was looked at, and something was on it. Once while the room is open:
    /// the rows' places are looked at each time.
    private var hasSeenDrawn = false
    private var shownSince: ContinuousClock.Instant?
    private var isReloading = false
    /// "Neu laden" had to ask the server: the live timeline showed nothing, so the list does not go back
    /// to it by itself (`goLiveAtEnd`).
    private(set) var mayGoLive = true

    init(tableView: UITableView, controller: TimelineTableViewController, coordinator: TimelineViewRepresentable.Coordinator,
         log: ChatDisplayLog = .shared, quiet: Duration = ChatEmptyRoom.quiet,
         item: @escaping @MainActor (IndexPath) -> RoomTimelineItemViewState?,
         bars: @escaping @MainActor () -> (top: CGFloat, bottom: CGFloat)) {
        self.tableView = tableView
        self.controller = controller
        self.coordinator = coordinator
        self.log = log
        self.quiet = quiet
        self.item = item
        self.bars = bars
        moving = tableView.publisher(for: \.contentOffset).sink { [weak self] _ in self?.restsSince = .now }
    }

    /// Rooms only: a thread has its first message and says itself when it has no reply.
    private var roomID: String? {
        switch coordinator.context.viewState.timelineKind {
        case .live, .detached: coordinator.context.viewState.roomID
        default: nil
        }
    }

    /// The room came on screen, its rows changed or it came to rest.
    func wake() {
        guard watching == nil, let roomID else { return }
        restsSince = .now
        ChatEmptyRooms.shared.watches[roomID] = { [weak self] in self }
        watching = Task { [weak self] in
            await self?.watch(roomID)
            self?.watching = nil
        }
    }

    private func watch(_ roomID: String) async {
        while !Task.isCancelled {
            let rest = shownSince == nil ? quiet - restsSince.duration(to: .now) : .milliseconds(500)
            if rest > .zero { try? await Task.sleep(for: rest) }
            guard let tableView, tableView.window != nil, controller != nil else { return say(nil, in: roomID) }
            guard UIApplication.shared.applicationState == .active else { return } // woken again when it is
            guard !isReloading, shownSince != nil || restsSince.duration(to: .now) >= quiet else {
                if isReloading { try? await Task.sleep(for: .milliseconds(500)) }
                continue
            }
            #if DEBUG
            if breakForTest(tableView) { continue }
            #endif
            let verdict = await verdict(roomID)
            guard !isReloading else { continue }
            switch verdict {
            case .showsMessages:
                if let shownSince, ChatEmptyRooms.shared.notices[roomID] == .showsNothing {
                    log.add("Nachrichten sind von allein wieder da, nach \(shownSince.duration(to: .now).components.seconds) s", numbers())
                }
                return say(nil, in: roomID)
            case .notYet:
                // The five seconds begin when the sign is gone.
                if shownSince == nil { restsSince = .now }
            case .isEmpty:
                say(.isEmpty, in: roomID)
            case .showsNothing:
                guard ChatEmptyRooms.shared.notices[roomID] != .showsNothing else { continue }
                // Not in the middle of a change.
                try? await Task.sleep(for: .milliseconds(500))
                guard !isReloading, await self.verdict(roomID) == .showsNothing, !isReloading else { continue }
                log.add("Raum zeigt keine Nachrichten", numbers())
                say(.showsNothing, in: roomID)
            }
        }
    }

    private func say(_ notice: ChatEmptyRooms.Notice?, in roomID: String) {
        let old = ChatEmptyRooms.shared.notices[roomID]
        // Another list of the same room, on a second screen, keeps its own word.
        guard notice != nil || shownSince != nil else { return }
        shownSince = notice == nil ? nil : shownSince ?? .now
        guard old != notice else { return }
        ChatEmptyRooms.shared.notices[roomID] = notice
        let words: String? = switch notice {
        case .isEmpty: ChatEmptyRoomNotice.empty
        case .showsNothing: ChatEmptyRoomNotice.nothing
        default: nil
        }
        if let words { UIAccessibility.post(notification: .announcement, argument: words) }
    }

    // MARK: Looking

    private func verdict(_ roomID: String) async -> ChatEmptyRoom.Verdict {
        guard var look = look(roomID) else { return .notYet }
        if look.messages == 0, look.startReached { look.knowsMessage = await knowsMessage(roomID) }
        return ChatEmptyRoom.verdict(look)
    }

    private func look(_ roomID: String) -> ChatEmptyRoom.Look? {
        guard let tableView, let controller, let window = tableView.window else { return nil }
        var look = ChatEmptyRoom.Look()
        look.isInFront = UIApplication.shared.applicationState == .active && ChatKitReads.isOnScreen?(roomID, nil) ?? true
        look.isMoving = tableView.isTracking || tableView.isDecelerating || tableView.isScrollAnimating
        look.isLive = controller.isLive
        look.startReached = controller.paginationState.backward == .endReached
        look.messages = controller.timelineItemsDictionary.values.count(where: Self.isMessage)

        let covered = bars(), height = controller.view.bounds.height
        look.isCovered = height - covered.top - covered.bottom < 100
            && controller.view.keyboardLayoutGuide.layoutFrame.height > controller.view.safeAreaInsets.bottom + 1
        var messages = CGRect.null
        for (path, cell) in tableView.visibleCells.compactMap({ cell in tableView.indexPath(for: cell).map { ($0, cell) } }) {
            guard let item = item(path), let part = seen(cell, between: covered.top, height - covered.bottom, in: controller.view) else { continue }
            if case .paginationIndicator = item.type { look.showsLoading = true }
            if Self.isMessage(item) { messages = messages.union(part) }
        }
        look.showsLoading = look.showsLoading || controller.view.subviews.contains {
            ($0 as? UIActivityIndicatorView)?.isAnimating == true && $0.accessibilityIdentifier == "room.loading"
        }
        look.showsMessage = !messages.isNull
        if look.isInFront, look.showsMessage, !hasSeenDrawn, window.rootViewController?.presentedViewController == nil {
            // Without the arrow at the right.
            messages.size.width *= 0.75
            let notice = ChatEmptyRooms.shared.notices[roomID] == nil ? nil : ChatEmptyRooms.shared.places[roomID]
            look.showsMessage = Self.isDrawn(controller.view.convert(messages, to: window), in: window, besides: notice)
            hasSeenDrawn = look.showsMessage
        }
        return look
    }

    private static func isMessage(_ item: RoomTimelineItemViewState) -> Bool {
        guard case .event = item.identifier else { return false }
        return switch item.type {
        case .state, .group: false
        default: true
        }
    }

    /// The part of a row between the bars; nil when there is none, or the row is see-through.
    private func seen(_ cell: UITableViewCell, between top: CGFloat, _ bottom: CGFloat, in view: UIView) -> CGRect? {
        guard bottom > top, cell.contentView.alpha > 0.05, !cell.contentView.isHidden else { return nil }
        var next: UIView? = cell
        while let current = next {
            guard !current.isHidden, current.alpha > 0.05 else { return nil }
            next = current.superview
        }
        let part = cell.convert(cell.bounds, to: view).intersection(CGRect(x: 0, y: top, width: view.bounds.width, height: bottom - top))
        return part.isNull || part.height < 8 || part.width < 8 ? nil : part
    }

    /// Whether the screen shows anything there but one colour, the notice left out. The picture is looked at
    /// and thrown away.
    static func isDrawn(_ area: CGRect, in window: UIWindow, besides notice: CGRect? = nil) -> Bool {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        var hasPicture = false
        let picture = UIGraphicsImageRenderer(size: area.size, format: format).image { _ in
            hasPicture = window.drawHierarchy(in: window.bounds.offsetBy(dx: -area.minX, dy: -area.minY), afterScreenUpdates: false)
        }
        guard hasPicture, let image = picture.cgImage else { return true } // it cannot be told
        var grey = [UInt8](repeating: 0, count: image.width * image.height)
        let isRead = grey.withUnsafeMutableBytes { bytes -> Bool in
            guard let context = CGContext(data: bytes.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                          bytesPerRow: image.width, space: CGColorSpaceCreateDeviceGray(),
                                          bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            return true
        }
        guard isRead else { return true }
        let leftOut = (notice ?? .null).insetBy(dx: -2, dy: -2).offsetBy(dx: -area.minX, dy: -area.minY)
        var dark = UInt8.max, light = UInt8.min
        for y in 0..<image.height {
            for x in 0..<image.width where !leftOut.contains(CGPoint(x: x, y: y)) {
                let point = grey[y * image.width + x]
                dark = min(dark, point)
                light = max(light, point)
            }
        }
        return Int(light) - Int(dark) > 40
    }

    /// "The start is reached" alone is no proof that nobody wrote: the device can have lost what is older.
    private func knowsMessage(_ roomID: String) async -> Bool {
        if let room = ChatNewsStore.shared.rooms[roomID], Self.holdsMessage(room) { return true }
        guard let client = ChatKitAccount.session?.clientProxy.client, let room = try? client.getRoom(roomId: roomID) else { return false }
        return Self.isMessage(await room.latestEvent())
    }

    /// The marks know of joins and new names as well.
    nonisolated static func holdsMessage(_ room: ChatNews.Room) -> Bool {
        !room.threads.isEmpty || room.posts.contains { $0.kind == .message }
    }

    /// The SDK's latest event can be the reader's own way into the room, too.
    nonisolated static func isMessage(_ latest: LatestEventValue) -> Bool {
        switch latest {
        case .remote(_, _, _, _, .msgLike), .local(_, _, _, .msgLike, _): true
        default: false
        }
    }

    private func numbers() -> ChatListNumbers {
        var numbers = ChatListNumbers()
        guard let tableView, let controller else { return numbers }
        numbers.isLive = controller.isLive
        numbers.startReached = controller.paginationState.backward == .endReached
        numbers.rows = (0..<tableView.numberOfSections).reduce(0) { $0 + tableView.numberOfRows(inSection: $1) }
        numbers.messages = controller.timelineItemsDictionary.values.count(where: Self.isMessage)
        numbers.built = tableView.visibleCells.count
        numbers.contentHeight = tableView.contentSize.height
        numbers.offset = tableView.contentOffset.y
        numbers.insetBelow = tableView.contentInset.top
        numbers.insetAbove = tableView.contentInset.bottom
        numbers.alpha = tableView.alpha
        if let window = tableView.window {
            let frame = controller.view.convert(controller.view.bounds, to: window), covered = bars()
            numbers.frame = frame.minY...max(frame.minY, frame.maxY)
            let top = frame.minY + covered.top, bottom = frame.maxY - covered.bottom
            if bottom >= top { numbers.free = top...bottom }
        }
        return numbers
    }

    // MARK: "Neu laden"

    /// First the list is laid out anew at its newest message; if that shows nothing, the server is asked
    /// for it. The log keeps how it stood before, and which of the two helped.
    func reload() async {
        guard !isReloading, let roomID else { return }
        isReloading = true
        defer {
            isReloading = false
            wake()
        }
        log.add("Neu laden getippt", numbers())
        say(.isReloading, in: roomID)
        layOutAnew()
        if await showsMessages(roomID, within: .seconds(1.5)) { return helped("Neu laden: neu ausgelegt hat geholfen", roomID) }
        if let newest = await newestMessage(roomID) {
            mayGoLive = false
            let place = ChatNewsStore.Place(roomID: roomID, root: nil)
            ChatVisits.shared.goes(place, to: newest, as: .search)
            ChatEmptyRooms.shared.needsAnotherTimeline.insert(roomID)
            defer { ChatEmptyRooms.shared.needsAnotherTimeline.remove(roomID) }
            coordinator.send(viewAction: .focusOnEventID(newest))
            if await showsMessages(roomID, within: .seconds(15)) { return helped("Neu laden: vom Server geholt hat geholfen", roomID) }
            mayGoLive = true
            log.add("Neu laden: nichts hat geholfen", numbers())
        } else {
            log.add("Neu laden: neu ausgelegt hat nicht geholfen, keine Antwort vom Server", numbers())
        }
        say(.showsNothing, in: roomID)
    }

    private func helped(_ how: String, _ roomID: String) {
        log.add(how, numbers())
        say(nil, in: roomID)
    }

    private func layOutAnew() {
        guard let tableView, let controller else { return }
        #if DEBUG
        isLaidOutAnew = true
        #endif
        // Setting it reloads every row, whatever its value (TimelineTableViewController).
        let hidesMedia = controller.hideTimelineMedia
        controller.hideTimelineMedia = hidesMedia
        tableView.layoutIfNeeded()
        tableView.setContentOffset(CGPoint(x: 0, y: -max(1, tableView.contentInset.top)), animated: false)
        tableView.layoutIfNeeded()
    }

    private func showsMessages(_ roomID: String, within limit: Duration) async -> Bool {
        let start = ContinuousClock.now
        while start.duration(to: .now) < limit {
            try? await Task.sleep(for: .milliseconds(300))
            #if DEBUG
            if let tableView, breakForTest(tableView) { continue }
            #endif
            if look(roomID)?.showsMessage == true { return true }
        }
        return false
    }

    /// The newest message of the room's own timeline, from the server; no reply in a thread and no edit.
    private func newestMessage(_ roomID: String) async -> String? {
        guard !ChatKitNetwork.isOffline.value, let client = ChatKitAccount.session?.clientProxy.client,
              let session = try? client.session(),
              let filter = #"{"types":["m.room.message"]}"#.addingPercentEncoding(withAllowedCharacters: .alphanumerics),
              let request = MatrixREST.request(homeserver: client.homeserver(),
                                               path: "/_matrix/client/v3/rooms/\(MatrixREST.segment(roomID))/messages?dir=b&limit=100&filter=\(filter)",
                                               token: session.accessToken, timeout: 10),
              let answer = try? await MatrixREST.send(request), answer.ok else { return nil }
        return Self.newest(in: answer.data)
    }

    nonisolated static func newest(in answer: Data) -> String? {
        let events = (try? JSONSerialization.jsonObject(with: answer) as? [String: Any])?["chunk"] as? [[String: Any]]
        return events?.first { event in
            let relation = (event["content"] as? [String: Any])?["m.relates_to"] as? [String: Any], kind = relation?["rel_type"] as? String
            return kind != "m.thread" && kind != "m.replace" && (event["unsigned"] as? [String: Any])?["redacted_because"] == nil
        }?["event_id"] as? String
    }

    #if DEBUG
    /// For EmptyRoomUITests: the list stands far from its messages. "once": until it is laid out anew;
    /// "live": the room's own timeline each time, so that only the server helps.
    private static let broken = ProcessInfo.processInfo.environment["IPHONEBLOG_EMPTY_ROOM"]
    private var isLaidOutAnew = false

    /// - Returns: whether it was moved just now.
    private func breakForTest(_ tableView: UITableView) -> Bool {
        guard let broken = Self.broken, controller?.isLive == true, broken == "live" || !isLaidOutAnew,
              controller?.timelineItemsDictionary.values.contains(where: Self.isMessage) == true,
              tableView.contentOffset.y <= tableView.contentSize.height else { return false }
        tableView.contentOffset.y = tableView.contentSize.height + 5000
        return true
    }
    #endif
}

/// In the middle of the room, in place of its messages.
struct ChatEmptyRoomNotice: View {
    static let nothing = "Hier werden gerade keine Nachrichten angezeigt."
    static let empty = "Noch keine Nachrichten"

    let roomID: String
    @ObservedObject private var rooms = ChatEmptyRooms.shared
    private var style: ChatKitStyle { ChatKitStyle.current }

    var body: some View {
        if let notice = rooms.notices[roomID] {
            VStack(spacing: 14) {
                Text(notice == .isEmpty ? Self.empty : Self.nothing)
                    .font(.body)
                    .foregroundStyle(style.colors.ink2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier(notice == .isEmpty ? "room.empty" : "room.showsNothing")
                if notice != .isEmpty {
                    Button { rooms.reload(roomID) } label: {
                        ZStack {
                            Text("Neu laden").opacity(notice == .isReloading ? 0 : 1)
                            if notice == .isReloading { ProgressView().tint(style.colors.accent) }
                        }
                        .font(.body.weight(.semibold))
                        .foregroundStyle(style.colors.accent)
                        .padding(.horizontal, 20)
                        .frame(minHeight: 44)
                        .background(style.colors.accentSoft, in: .capsule)
                        .contentShape(.capsule)
                    }
                    .buttonStyle(.plain)
                    .disabled(notice == .isReloading)
                    .accessibilityLabel(notice == .isReloading ? "Wird geladen" : "Neu laden")
                    .accessibilityIdentifier("room.reload")
                }
            }
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { rooms.places[roomID] = $0 }
            .padding(.horizontal, 32)
            .frame(maxWidth: 440)
        }
    }
}
