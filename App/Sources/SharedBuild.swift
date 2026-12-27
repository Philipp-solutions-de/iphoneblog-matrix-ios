import Foundation

/// One build at a time: a caller that comes while one runs waits for it and gets its value, and
/// no second one starts. The sign-in's client (AppModel.freshClient, ios#578): the sign-in
/// screen's server probe after a sign-out built one, and a sign-in tapped meanwhile built a
/// second, so the login could start on one client and its callback reach the other.
@MainActor
final class SharedBuild<Value: Sendable> {
    private var running: Task<Value, Error>?

    func value(_ make: @escaping @MainActor () async throws -> Value) async throws -> Value {
        if let running { return try await running.value }
        let task = Task { @MainActor in try await make() }
        running = task
        defer { if running == task { running = nil } }
        return try await task.value
    }
}
