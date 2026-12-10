import Foundation

/// An expired access token is not a sign-out (#328). The app sends the Matrix token it holds;
/// the SDK refreshes that token only when one of its own calls is refused, so after a while in
/// the background our own routes (WordPress's episodes and feed, the Blog files) refused it with
/// 401 and the app said the sign-in no longer counts, until "Nochmal versuchen" went through.
/// Now a 401 asks for a fresh token once and sends once more; only that second answer counts.
/// No loop: a refused fresh token, or none, is the answer as it came.
enum TokenRetry {
    /// A fresh token after `refused` was refused, or nil when there is none.
    typealias Refresh = @Sendable (_ refused: String) async -> String?

    static func send<Answer>(token: String, refresh: Refresh, status: (Answer) -> Int,
                             _ request: (String) async throws -> Answer) async throws -> Answer {
        let first = try await request(token)
        guard status(first) == 401, let fresh = await refresh(token), fresh != token else { return first }
        return try await request(fresh)
    }
}
