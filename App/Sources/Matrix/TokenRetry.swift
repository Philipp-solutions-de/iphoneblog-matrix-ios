import Foundation

/// An expired access token is not a sign-out (#328). The app sends the Matrix token it holds;
/// the SDK refreshes that token only when one of its own calls is refused, so after a while in
/// the background our own routes (WordPress's episodes and feed, the Blog files) refused it with
/// 401 and the app said the sign-in no longer counts, until "Nochmal versuchen" went through.
/// Now a 401 asks for a fresh token once and sends once more; only that second answer counts.
/// No loop: a refused fresh token, or none, is the answer as it came. When the refresh itself got
/// no answer the 401 says nothing about the sign-in, and the call fails as a lost connection
/// (ios#579).
enum TokenRetry {
    enum Refreshed: Equatable, Sendable {
        case fresh(String)
        /// There is no other token: the sign-in server refused, or the token still counts there.
        case refused
        /// The sign-in server did not answer properly: nobody knows yet.
        case noAnswer
    }

    /// Asks for a fresh token after `refused` was refused.
    typealias Refresh = @Sendable (_ refused: String) async -> Refreshed

    static func send<Answer>(token: String, refresh: Refresh, status: (Answer) -> Int,
                             _ request: (String) async throws -> Answer) async throws -> Answer {
        let first = try await request(token)
        guard status(first) == 401 else { return first }
        switch await refresh(token) {
        case .fresh(let fresh) where fresh != token: return try await request(fresh)
        case .fresh, .refused: return first
        case .noAnswer: throw URLError(.cannotConnectToHost)
        }
    }
}
