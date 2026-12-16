import Combine
import Foundation
import OSLog
import UIKit
import UserNotifications

/// Where the delivered pushes are: Notification Center, or a test's shelf.
@MainActor
protocol PushShelf: Sendable {
    func delivered() async -> [(id: String, userInfo: [AnyHashable: Any])]
    func remove(_ ids: [String])
}

/// **A push read elsewhere leaves the lock screen** (ios#417). A message read on the web, on
/// another device or in this app left its push in Notification Center.
///
/// How the phone learns it: from this account's receipts, which the sync brings (ReadState). When
/// another device reads, the server also sends a badge-only push, but Sygnal sends it as a bare
/// `aps.badge` with no `mutable-content` and no `content-available`, so iOS changes the icon's
/// number and wakes neither the extension nor the app. So the app sweeps when it can know: when it
/// comes to the front, when the sync changes the rooms (a receipt from elsewhere arrives with it),
/// and after it applies receipts (ReadState's revision, this device's own at once).
///
/// A push goes when its event is read by ReadState's rule (`isUnread` false): the thread's own or
/// the unthreaded receipt for a thread reply, the main or unthreaded one for a room message. A push
/// whose event time is unknown stays: never guess.
enum ReadPushes {
    private static let log = Logger(subsystem: Brand.bundleID, category: "read-pushes")

    /// The event's server time, which the extension puts in the push (`eventTimeKey`, ms).
    static func eventDate(from userInfo: [AnyHashable: Any]) -> Date? {
        let millis: Double? = switch userInfo[PushActions.eventTimeKey] {
        case let number as NSNumber: number.doubleValue
        case let text as String: Double(text)
        default: nil
        }
        guard let millis, millis > 0 else { return nil }
        return Date(timeIntervalSince1970: millis / 1000)
    }

    /// Removes the delivered pushes this account has read, and returns their ids. `refresh`:
    /// first read the receipts the sync has brought for their timelines; without it, only what
    /// ReadState already knows counts (after it applied a receipt).
    @MainActor
    @discardableResult
    static func sweep(state: ReadState, shelf: PushShelf, refresh: Bool) async -> [String] {
        guard !state.ownUserID.isEmpty else { return [] }
        let pushes = await shelf.delivered().compactMap { push -> (id: String, target: PushActions.Target, date: Date?)? in
            guard let target = PushActions.Target(userInfo: push.userInfo) else { return nil }
            return (push.id, target, eventDate(from: push.userInfo))
        }
        guard !pushes.isEmpty else { return [] }
        if refresh {
            var asked = Set<String>()
            for push in pushes where asked.insert(ReadState.key(push.target.roomID, ReadThread(root: push.target.threadRoot))).inserted {
                await state.refresh(roomID: push.target.roomID, root: push.target.threadRoot)
            }
        }
        var read: [String] = []
        for push in pushes {
            var date = push.date
            if date == nil { date = await state.eventDate(roomID: push.target.roomID, eventID: push.target.eventID) }
            guard let date, !state.ownUserID.isEmpty else { continue }
            if !state.isUnread(roomID: push.target.roomID, root: push.target.threadRoot, date: date) {
                read.append(push.id)
            }
        }
        if !read.isEmpty {
            shelf.remove(read)
            log.info("removed \(read.count, privacy: .public) pushes read elsewhere")
        }
        return read
    }
}

/// Notification Center as the shelf.
struct DeliveredPushes: PushShelf {
    func delivered() async -> [(id: String, userInfo: [AnyHashable: Any])] {
        await UNUserNotificationCenter.current().deliveredNotifications().map {
            ($0.request.identifier, $0.request.content.userInfo)
        }
    }

    func remove(_ ids: [String]) {
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }
}

/// When the session sweeps (ReadPushes): in front, after the sync changed the rooms, after a
/// receipt was applied, and every `interval` while the app is in front. The last one is for a
/// thread read elsewhere: its receipt changes no room in the room list, so nothing else fires
/// (measured against Synapse, ReadElsewherePushTests). A tick with no message push delivered
/// asks nothing; one with pushes reads the SDK's store, no server. One sweep at a time; one asked
/// for meanwhile runs after it.
@MainActor
final class ReadPushSweeper {
    private let state: ReadState
    private let shelf: PushShelf
    private let interval: Duration
    private var watches: Set<AnyCancellable> = []
    private var observers: [NSObjectProtocol] = []
    private var ticking: Task<Void, Never>?
    private var running = false
    /// A sweep asked for while one ran; true: with refresh.
    private var queued: Bool?

    /// `shelf` nil: Notification Center.
    init(state: ReadState = .shared, shelf: PushShelf? = nil, interval: Duration = .seconds(20)) {
        self.state = state
        self.shelf = shelf ?? DeliveredPushes()
        self.interval = interval
    }

    /// `roomsChanged`: fires when the sync changes the room list (unread counts, new messages).
    func attach(roomsChanged: AnyPublisher<Void, Never>) {
        detach()
        roomsChanged
            .debounce(for: .seconds(1), scheduler: RunLoop.main)
            .sink { [weak self] in self?.sweep(refresh: true) }
            .store(in: &watches)
        state.$revision.dropFirst().removeDuplicates()
            .debounce(for: .milliseconds(500), scheduler: RunLoop.main)
            .sink { [weak self] _ in self?.sweep(refresh: false) }
            .store(in: &watches)
        let center = NotificationCenter.default
        observers = [
            center.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    self?.sweep(refresh: true)
                    self?.tick()
                }
            },
            center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.stopTicking() }
            },
        ]
        sweep(refresh: true)
        if UIApplication.shared.applicationState != .background { tick() }
    }

    func detach() {
        watches = []
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
        stopTicking()
        queued = nil
    }

    private func tick() {
        ticking?.cancel()
        let interval = interval
        ticking = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: interval)
                guard !Task.isCancelled, let self else { return }
                sweep(refresh: true)
            }
        }
    }

    private func stopTicking() {
        ticking?.cancel()
        ticking = nil
    }

    func sweep(refresh: Bool) {
        guard !running else {
            queued = (queued ?? false) || refresh
            return
        }
        running = true
        let state = state, shelf = shelf
        Task { @MainActor [weak self] in
            // A server that does not answer an event's time must not hold the next sweep.
            _ = try? await Deadline.run(seconds: 15) { @MainActor in
                await ReadPushes.sweep(state: state, shelf: shelf, refresh: refresh)
            }
            guard let self else { return }
            running = false
            if let again = queued {
                queued = nil
                sweep(refresh: again)
            }
        }
    }
}
