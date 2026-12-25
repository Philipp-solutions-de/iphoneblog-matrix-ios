//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import UIKit

/// Stops the chat's sync when the app goes to the background, with time from iOS for it.
///
/// iOS ends an app that is suspended while it writes to the chat's database, which lies in the
/// storage shared with the extensions (0xdead10cc, hub#209). The SDK's stop() ends the sync but
/// does not wait for writes already under way (matrix-org/matrix-rust-sdk#6366), and a read receipt
/// can still be on its way. So the time is kept a little longer. This is a fixed wait: it does not
/// know when the last write is done. Client.pause() would, but until resume() every call to the
/// database fails, a push's reply and "read" buttons included.
@MainActor
enum BackgroundStop {
    /// How long the time is kept after the sync has stopped. iOS gives about 30 s in all.
    static let lastWrites = Duration.seconds(5)

    /// iOS' background time, replaced in tests.
    struct Time {
        /// Asks for time. The closure runs when iOS wants it back early.
        var ask: (@escaping @MainActor () -> Void) -> UIBackgroundTaskIdentifier
        var giveBack: (UIBackgroundTaskIdentifier) -> Void
        var wait: (Duration) async -> Void

        static let system = Time(
            ask: { expired in
                UIApplication.shared.beginBackgroundTask(withName: "chat-stop") { MainActor.assumeIsolated { expired() } }
            },
            giveBack: { UIApplication.shared.endBackgroundTask($0) },
            wait: { try? await Task.sleep(for: $0) })
    }

    /// `restart` runs after the stop when the app is in front again by then (`isInFront`): a stop
    /// that comes through after the start of a quick return must not leave the chat without sync.
    static func run(time: Time = .system, stop: () async -> Void,
                    isInFront: () -> Bool = { false }, restart: () async -> Void = {}) async {
        var task = UIBackgroundTaskIdentifier.invalid
        let giveBack = {
            guard task != .invalid else { return }
            time.giveBack(task)
            task = .invalid
        }
        task = time.ask(giveBack)
        await stop()
        if isInFront() {
            await restart()
        } else {
            await time.wait(lastWrites)
        }
        giveBack()
    }
}
