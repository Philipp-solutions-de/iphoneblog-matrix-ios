import MediaPlayer

/// The skip buttons on the lock screen, in Control Center and in the Apple Watch's "Jetzt läuft":
/// 15 s back and 30 s forward, as podcast apps have them. The system shows one interval per
/// direction. They move the lock screen's player, NowPlaying.current, the one holder for both
/// (ios#472): the player that last started, until it stops. A stopped player is never moved. In
/// the player a double tap jumps 10 s.
@MainActor
enum NowPlayingSkip {
    static let back: Double = 15
    static let forward: Double = 30

    private static var installed = false

    static func install(center: MPRemoteCommandCenter = .shared()) {
        guard !installed else { return }
        installed = true
        center.skipBackwardCommand.preferredIntervals = [NSNumber(value: back)]
        center.skipForwardCommand.preferredIntervals = [NSNumber(value: forward)]
        center.skipBackwardCommand.isEnabled = true
        center.skipForwardCommand.isEnabled = true
        RemoteCommandTargets.add(center.skipBackwardCommand) { event in handle(event, sign: -1, fallback: back) }
        RemoteCommandTargets.add(center.skipForwardCommand) { event in handle(event, sign: 1, fallback: forward) }
    }

    /// Seconds to move for a command: the event's interval, or the default.
    nonisolated static func seconds(interval: Double?, sign: Double, fallback: Double) -> Double {
        let value = (interval ?? 0) > 0 ? interval! : fallback
        return sign * value
    }

    private nonisolated static func handle(_ event: MPRemoteCommandEvent, sign: Double, fallback: Double) -> MPRemoteCommandHandlerStatus {
        let by = seconds(interval: (event as? MPSkipIntervalCommandEvent)?.interval, sign: sign, fallback: fallback)
        // MediaPlayer calls its handlers on the main thread.
        return MainActor.assumeIsolated { move(by: by) }
    }

    /// One press: the holder's player moves, or nothing does when none holds it (stopped).
    static func move(by seconds: Double) -> MPRemoteCommandHandlerStatus {
        guard let player = NowPlaying.current else { return .noActionableNowPlayingItem }
        player.skip(seconds)
        return .success
    }
}

/// Adds a handler to a lock-screen command and counts it: every press runs every handler, so a
/// command with two moves the player twice (ios#383). MediaPlayer cannot list a command's handlers.
@MainActor
enum RemoteCommandTargets {
    private static var counts: [ObjectIdentifier: Int] = [:]

    static func add(_ command: MPRemoteCommand,
                    _ handler: @escaping (MPRemoteCommandEvent) -> MPRemoteCommandHandlerStatus) {
        command.addTarget(handler: handler)
        counts[ObjectIdentifier(command), default: 0] += 1
    }

    static func count(_ command: MPRemoteCommand) -> Int { counts[ObjectIdentifier(command)] ?? 0 }
}
