import Foundation
import MatrixRustSDK

/// Keeps the SDK's send queues going (ios#606). When a message cannot go out because of the network or
/// a server that is down, the SDK keeps it and switches that room's sending off, for later messages
/// too, until the app switches it on again. It did not: such messages stayed on the phone for good.
///
/// Sending goes on when the network or the sync is back, when the app comes to the front, at every
/// start and with the next message; and, while the app is in front, by itself after 2, 4, 8 … 60 s, so
/// a server that is down is not hammered. The SDK sends a room's messages in the order they were
/// written, each under its own transaction ID, so the server takes none twice. A message the server
/// refused stays where it is: only its writer sends it again.
@MainActor
final class SendQueueKeeper {
    private let enable: () async -> Void
    private let canReach: () -> Bool
    private let wait: (Duration) async throws -> Void
    private var retry: Task<Void, Never>?
    private var failures = 0
    /// The app is in front, and signed in.
    private var isOn = true
    private var hasEnded = false
    private var settling: Task<Void, Never>?
    private var updates: TaskHandle?

    /// `canReach`: false while the phone knows that it has no network; `resume()` follows when it is back.
    init(enable: @escaping () async -> Void, canReach: @escaping () -> Bool,
         wait: @escaping (Duration) async throws -> Void = { try await Task.sleep(for: $0, tolerance: .milliseconds(200)) }) {
        self.enable = enable
        self.canReach = canReach
        self.wait = wait
    }

    convenience init(client: Client) {
        self.init(enable: { await client.enableAllSendQueues(enable: true) },
                  canReach: { !ConnectionStatus.shared.offline })
    }

    /// Listens to what becomes of the messages sent. Again after `start()`: nothing happens.
    func attach(to client: Client) async {
        guard updates == nil, !hasEnded else { return }
        let handle = try? await client.subscribeToSendQueueUpdates(listener: Listener { [weak self] update in
            Task { @MainActor in self?.heard(update) }
        })
        // Signed out meanwhile.
        if hasEnded { handle?.cancel() } else { updates = handle }
    }

    /// The network or the app is back: at once, and from the shortest pause again.
    func resume() {
        isOn = true
        failures = 0
        goOn()
    }

    /// The sync is back once it has run for two seconds. With a server that answers but cannot sync,
    /// it says "running" again and again, many times a second: each would start the pauses anew.
    func syncChanged(isRunning: Bool) {
        settling?.cancel()
        settling = nil
        guard isRunning, isOn else { return }
        settling = Task { [weak self, wait] in
            try? await wait(Self.syncSettles)
            guard let self, !Task.isCancelled else { return }
            settling = nil
            resume()
        }
    }

    static let syncSettles = Duration.seconds(2)

    /// In the background and after signing out nothing starts by itself.
    func pause() {
        isOn = false
        retry?.cancel()
        retry = nil
        settling?.cancel()
        settling = nil
    }

    func stop() {
        hasEnded = true
        pause()
        updates?.cancel()
        updates = nil
    }

    enum Event { case written, sent, failed(isRecoverable: Bool) }

    func heard(_ event: Event) {
        switch event {
        case .written:
            // The person waits for this one: not until the pause is over.
            if retry != nil { goOn() }
        case .sent:
            failures = 0
        case .failed(isRecoverable: true):
            goOnLater()
        case .failed(isRecoverable: false):
            break
        }
    }

    private func heard(_ update: RoomSendQueueUpdate) {
        switch update {
        case .newLocalEvent: heard(.written)
        case .sentEvent: heard(.sent)
        case .sendError(_, _, let isRecoverable): heard(.failed(isRecoverable: isRecoverable))
        default: break
        }
    }

    private func goOn() {
        guard isOn, canReach() else { return }
        retry?.cancel()
        retry = nil
        Task { await enable() }
    }

    /// One pause for all rooms: several fail together when the network goes.
    private func goOnLater() {
        guard isOn, retry == nil else { return }
        failures += 1
        let pause = Self.pause(after: failures)
        retry = Task { [weak self, wait] in
            try? await wait(pause)
            guard let self, !Task.isCancelled else { return }
            retry = nil
            goOn()
        }
    }

    static func pause(after failures: Int) -> Duration {
        .seconds(min(60, pow(2, Double(min(failures, 6)))))
    }

    private final class Listener: SendQueueRoomUpdateListener, @unchecked Sendable {
        let onChange: (RoomSendQueueUpdate) -> Void
        init(_ onChange: @escaping (RoomSendQueueUpdate) -> Void) { self.onChange = onChange }
        func onUpdate(roomId: String, update: RoomSendQueueUpdate) { onChange(update) }
    }
}
