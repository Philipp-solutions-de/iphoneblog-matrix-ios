//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// One way to call the Matrix client-server API by hand (ios#399), for what the SDK has no method
// for: the app's own calls (ChatSession.api and .call), ChatKit's thread list and read start, and
// the notification extension. It builds the URL, writes IDs into the path, adds the token and
// hands back the answer with its HTTP status, for that one call. Retrying with a fresh token is
// the caller's: the app's goes through AuthGuard (ChatSession.api).
// ChatKit, the app and the notification extension all compile this file (project.yml), so all
// of it stays internal: a public copy would clash in the app.

import Foundation

nonisolated enum MatrixREST {
    /// What an ID keeps unencoded in a path: RFC 3986's unreserved characters. "!", "$", ":",
    /// "@", "/", "?", "#" and anything not ASCII are percent-encoded; the server reads them back.
    private static let unreserved = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")

    /// A room, event or user ID (or any other value) as one path segment.
    static func segment(_ id: String) -> String {
        id.addingPercentEncoding(withAllowedCharacters: unreserved) ?? id
    }

    /// The homeserver's address with `path` (which starts with "/") after it.
    static func url(homeserver: String, path: String) -> URL? {
        URL(string: homeserver.trimmingCharacters(in: CharacterSet(charactersIn: "/")) + path)
    }

    /// A request with the access token. A body is sent as JSON unless `contentType` says
    /// otherwise; `contentType` alone is for a body sent apart (an upload). Without `timeout`
    /// the system's default applies.
    static func request(_ method: String = "GET", url: URL, token: String, body: Data? = nil,
                        contentType: String? = nil, timeout: TimeInterval? = nil) -> URLRequest {
        var request = timeout.map { URLRequest(url: url, timeoutInterval: $0) } ?? URLRequest(url: url)
        request.httpMethod = method
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body { request.httpBody = body }
        if let type = contentType ?? (body == nil ? nil : "application/json") {
            request.setValue(type, forHTTPHeaderField: "Content-Type")
        }
        return request
    }

    /// `request(url:)` for a path on the homeserver; nil when the two make no URL.
    static func request(_ method: String = "GET", homeserver: String, path: String, token: String, body: Data? = nil,
                        contentType: String? = nil, timeout: TimeInterval? = nil) -> URLRequest? {
        url(homeserver: homeserver, path: path).map {
            request(method, url: $0, token: token, body: body, contentType: contentType, timeout: timeout)
        }
    }

    /// The server's answer to one call.
    struct Answer: Sendable {
        let data: Data
        /// The HTTP status; 0 when the answer was not HTTP.
        let status: Int

        var ok: Bool { (200..<300).contains(status) }

        /// A 401 for a token the server no longer knows (M_UNKNOWN_TOKEN): an expired MAS token
        /// the SDK has not refreshed yet, or a signed-out device.
        var unknownToken: Bool {
            status == 401 && String(data: data.prefix(300), encoding: .utf8)?.contains("M_UNKNOWN_TOKEN") == true
        }

        /// A refused answer as the error the app's calls throw: a bad server response, with
        /// the status for `MatrixREST.status(of:)`.
        var failure: URLError {
            URLError(.badServerResponse, userInfo: [MatrixREST.statusKey: status])
        }
    }

    /// Sends the request and returns the answer, whatever its status. Throws only what the
    /// transport throws (no network, a timeout, a cancel).
    static func send(_ request: URLRequest, session: URLSession = .shared) async throws -> Answer {
        let (data, response) = try await session.data(for: request)
        return Answer(data: data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
    }

    private static let statusKey = "MatrixRESTStatus"

    /// The HTTP status a refused call carried (`Answer.failure`); nil for any other error.
    static func status(of error: Error) -> Int? {
        (error as? URLError)?.userInfo[statusKey] as? Int
    }
}
