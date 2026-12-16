import Foundation

/// Work with a time limit, for the jobs iOS gives about 30 seconds: the notification extension
/// filling a push, and a push's button run in the background (ios#403).
enum Deadline {
    /// The time ran out before the work finished.
    struct Passed: Error, CustomStringConvertible {
        let seconds: Double
        var description: String { "timed out after \(Int(seconds)) s" }
    }

    /// `work`'s result or error, or `Passed` once `seconds` passed, whichever comes first. At the
    /// deadline it returns even when the work does not stop (the SDK can hang on the store): the
    /// work is cancelled and its late result dropped.
    static func run<T: Sendable>(seconds: Double, _ work: @escaping @Sendable () async throws -> T) async throws -> T {
        let once = Once()
        return try await withCheckedThrowingContinuation { continuation in
            let job = Task {
                do {
                    let value = try await work()
                    if once.claim() { continuation.resume(returning: value) }
                } catch {
                    if once.claim() { continuation.resume(throwing: error) }
                }
            }
            Task {
                try? await Task.sleep(for: .seconds(seconds))
                if once.claim() {
                    job.cancel()
                    continuation.resume(throwing: Passed(seconds: seconds))
                }
            }
        }
    }
}

/// True for the first caller only.
final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var done = false

    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if done { return false }
        done = true
        return true
    }
}
