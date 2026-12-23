import Foundation

/// iphoneblog: one request for older messages at a time, and none lost (hub#142).
///
/// The timeline's table asks for the next page when the timeline's state changes, it scrolls or
/// its rows change. A request that came while the previous page was still ending was dropped.
/// When that page held nothing the room shows (only thread replies), the table saw no change
/// and nothing asked again: the room stayed empty until it was opened again.
///
/// Now such a request is made up once, right after the running page, unless that page failed
/// (no network: the next request comes from the table as before) or reached the start.
@MainActor
final class PagingGate {
    private var running: Task<Void, Never>?
    private var missed = false

    /// Whether a request is running.
    var isRunning: Bool { running != nil }

    /// Runs `work`, or remembers the request while another runs. `work` returns whether a
    /// request that came meanwhile may be made up: false when it failed or the start is reached.
    func request(_ work: @escaping @MainActor () async -> Bool) {
        guard running == nil else {
            missed = true
            return
        }
        running = Task { [weak self] in
            var again = true
            while again {
                self?.missed = false
                let goOn = await work()
                guard let self else { return }
                // Only a request that came during this page: each one made up needs a new request.
                again = goOn && missed
                if again { ChatOpenTrace.mark("paginate made up") }
            }
            self?.missed = false
            self?.running = nil
        }
    }
}
