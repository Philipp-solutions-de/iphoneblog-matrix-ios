import Foundation

/// A timeline's requests for the next page in one direction, one at a time. The table asks when
/// its messages do not fill the screen, and only when it sees something change. So whenever an ask
/// is held back here, `lookAgain` has the table check its rows once more afterwards.
@MainActor
final class ChatPageRequest {
    /// The pause after the first failure in a row, doubled with each further one up to 15 s.
    /// Without a network a request fails at once, and the table would ask in a loop.
    private static let pause = Duration.seconds(1)

    private var task: Task<Void, Never>?
    private var isPausing = false
    private var askedMeanwhile = false
    private var failures = 0

    /// `request` returns whether it succeeded.
    func ask(_ request: @escaping @MainActor () async -> Bool, lookAgain: @escaping @MainActor () -> Void) {
        guard task == nil else {
            askedMeanwhile = true
            return
        }
        askedMeanwhile = false
        task = Task { [weak self] in
            let succeeded = await request()
            guard let self else { return }
            if succeeded {
                failures = 0
            } else {
                failures += 1
                isPausing = true
                try? await Task.sleep(for: Self.pause * min(1 << min(failures - 1, 4), 15))
                isPausing = false
            }
            task = nil
            // Not after every success: an answer that changes nothing must not lead to the next ask.
            if askedMeanwhile || !succeeded { lookAgain() }
        }
    }

    /// Another timeline shows now: it does not wait for the old one's pause.
    func timelineChanged() {
        failures = 0
        if isPausing { task?.cancel() }
    }
}
