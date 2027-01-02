//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The account's own REST calls (ios#402, moved out of ChatSession.swift unchanged): the
// client-server and iphoneblog endpoints the SDK has no method for, their backoff, and the
// fresh tokens and AuthGuard probes they lean on. The requests themselves are MatrixREST's (ios#399).

import Foundation
import MatrixRustSDK

extension ChatSession {
    /// A client-server API call the SDK has no method for, with this session's token.
    /// After a 5xx answer or a network error the app's own calls hold back, 1 s doubling to 60 s
    /// with jitter, so a restarting server is not hit by every model at once (68 calls in one
    /// minute during a Synapse restart). An address that fails alone holds back only itself
    /// (`RequestPause`, ios#614). The backoff's state is `apiPause`; the network coming back ends
    /// it (ios#572).
    func api(_ method: String, _ path: String, body: Data? = nil) async throws -> Data {
        if stopped { throw URLError(.cancelled) }
        let address = RequestPause.address(method, path)
        if apiPause.isPaused(address) { throw URLError(.cannotConnectToHost) }
        do {
            let sent = Date()
            var answer = try await send(method, path, body: body)
            if answer.unknownToken {
                // Our calls take the token as it is; the SDK refreshes it. Check, then once more.
                guard await authGuard.confirmValid(path: path, requestSent: sent) else { throw URLError(.userAuthenticationRequired) }
                answer = try await send(method, path, body: body)
                if answer.unknownToken { throw TokenRefused.unknownToken }
            }
            // Any answer but a 5xx shows that the server is there.
            if answer.status < 500 { apiPause.answered(address) }
            // A refusal carries its own status (MatrixREST.status(of:)), so a caller can tell 403
            // from 429 (GIFLibraryAPI) or 404 from a failure (ThreadMarks) for this one call.
            guard answer.ok else { throw answer.failure }
            return answer.data
        } catch let error as URLError where Self.countsAsOutage(error.code, status: MatrixREST.status(of: error) ?? 0) {
            // A 500 is the server's own answer to this one request; the rest means it is away.
            apiPause.failed(address, isServerAway: MatrixREST.status(of: error) != 500)
            throw error
        }
    }

    /// What pauses our calls (the backoff): the server or the network failing, not a request
    /// the app itself cancelled (search cancels one per keystroke: "Comics" typed letter by
    /// letter paused every call for up to a minute, "Die Suche ist gerade nicht erreichbar"),
    /// not a token check, and not a 4xx answer.
    nonisolated static func countsAsOutage(_ code: URLError.Code, status: Int) -> Bool {
        switch code {
        case .cancelled, .userAuthenticationRequired: return false
        case .badServerResponse: return status >= 500
        default: return true
        }
    }

    private enum TokenRefused: Error { case unknownToken }

    // MARK: Fresh tokens for our own routes (#328)

    /// A fresh access token after one of our own routes refused `refused`. AuthGuard's check makes
    /// the SDK refresh it, and tells a refusal from a server that is away. Callers at the same time
    /// share one check.
    func refreshedToken(after refused: String) async -> TokenRetry.Refreshed {
        if let now = try? client.session().accessToken, now != refused { return .fresh(now) }
        let verdict = await authGuard.check()
        return Self.refreshed(after: refused, now: try? client.session().accessToken, verdict: verdict)
    }

    /// `now`: the token after the check. One check that ends in `.refused` proves nothing yet: a
    /// sign-in server that restarts looks the same. AuthGuard asks again and ends the session if
    /// it stays so.
    nonisolated static func refreshed(after refused: String, now: String?, verdict: AuthGuard.Verdict) -> TokenRetry.Refreshed {
        if let now, now != refused { return .fresh(now) }
        switch verdict {
        case .valid, .invalid: return .refused
        case .refused, .unreachable: return .noAnswer
        }
    }

    /// `refreshedToken(after:)` for the sources that run off the main actor.
    nonisolated var tokenRefresh: TokenRetry.Refresh {
        { [weak self] refused in await self?.refreshedToken(after: refused) ?? .refused }
    }

    /// What AuthGuard asks: one SDK request that refreshes the token when due (the user
    /// directory needs a token), whoami with the token as it is now, and whether MAS answers.
    var authProbes: AuthGuard.Probes {
        AuthGuard.Probes(
            sdkRequest: { [client, userID] in
                do {
                    _ = try await client.searchUsers(searchTerm: MentionsModel.localpart(userID), limit: 1)
                    return nil
                } catch {
                    return String(describing: error)
                }
            },
            whoami: { [client] in
                guard let token = try? client.session().accessToken,
                      let request = MatrixREST.request(homeserver: client.homeserver(), path: "/_matrix/client/v3/account/whoami",
                                                       token: token, timeout: 15),
                      let answer = try? await MatrixREST.send(request), answer.status != 0 else { return nil }
                return (answer.status, answer.data)
            },
            issuerUp: {
                var issuer = Brand.oauthIssuerURL.hasSuffix("/") ? Brand.oauthIssuerURL : Brand.oauthIssuerURL + "/"
                // SessionUITests: the fixture server in its place, so no test asks the real sign-in service.
                #if DEBUG && targetEnvironment(simulator)
                if let local = TestSwitches.value("IPHONEBLOG_SIGN_IN_ISSUER") { issuer = local }
                #endif
                guard let url = URL(string: issuer + ".well-known/openid-configuration") else { return false }
                let request = URLRequest(url: url, timeoutInterval: 15)
                guard let (_, response) = try? await URLSession.shared.data(for: request) else { return false }
                return (response as? HTTPURLResponse)?.statusCode == 200
            })
    }

    /// One call to our own endpoints, with the HTTP status for the caller to read (no backoff):
    /// "Kontaktdaten teilen" tells each refusal apart.
    func call(_ method: String, _ path: String, body: Data? = nil) async throws -> (Data, Int) {
        if stopped { throw URLError(.cancelled) }
        let sent = Date()
        let answer = try await send(method, path, body: body)
        // A stale token: AuthGuard checks (the SDK refreshes), then one more try (as api()).
        guard answer.unknownToken, await authGuard.confirmValid(path: path, requestSent: sent) else { return (answer.data, answer.status) }
        let again = try await send(method, path, body: body)
        return (again.data, again.status)
    }

    /// One request with the token as it is now, whatever the answer (MatrixREST, ios#399).
    private func send(_ method: String, _ path: String, body: Data?) async throws -> MatrixREST.Answer {
        guard let request = MatrixREST.request(method, homeserver: client.homeserver(), path: path,
                                               token: try client.session().accessToken, body: body) else { throw URLError(.badURL) }
        return try await MatrixREST.send(request)
    }
}

/// The backoff of the app's own calls: 1 s doubling to 60 s with jitter after an outage, ended by
/// an answer's success only for the count, and wholly by the network coming back (ios#572).
///
/// **One address failing is not an outage** (ios#614). Every call waited for every failure, so a
/// single request that failed and was asked again each time the pause ended held all the others back
/// for longer and longer: the counts of "Für dich" never went out. So:
/// - A failed address waits by itself, and its next failure holds back nobody else.
/// - All wait when the server seems away: at an address's first failure, and with each further one
///   while two addresses or more have failed and nothing was answered in between.
/// - After a pause the addresses that have not failed go first: their answer shows who is alone.
struct RequestPause: Equatable {
    private struct Trouble: Equatable {
        var failures = 0
        var until = Date.distantPast
        /// Another address was answered after this one failed.
        var isAlone = false
    }

    /// Everybody's pause.
    private(set) var until = Date.distantPast
    private(set) var failures = 0
    /// By address, until it is answered.
    private var troubles: [String: Trouble] = [:]
    /// Failed since the last answer from any address.
    private var unanswered: Set<String> = []
    /// Asked for by the reader's tap: the next call goes out whatever waits (ios#626).
    private var tapped: Set<String> = []

    /// How long the addresses that failed let the others go first.
    static let headStart: TimeInterval = 1

    /// What a call asks for, without the query: a page or a filter is no other address.
    static func address(_ method: String, _ path: String) -> String { method + " " + path.prefix { $0 != "?" } }

    /// Everybody waits.
    func isPaused(at now: Date = Date()) -> Bool { now < until }

    /// Everybody waits, or the ones that failed let the others go first: for who asks again. A try
    /// in that second would be refused unsent, and its caller would wait twice as long for the next.
    func isPausedForRepeats(at now: Date = Date()) -> Bool { now < until.addingTimeInterval(Self.headStart) }

    /// This address waits, with everybody or by itself.
    func isPaused(_ address: String, at now: Date = Date()) -> Bool { !tapped.contains(address) && now < end(for: address) }

    /// The reader asks for it by a tap: one call to this address goes out at once. Its failure counts
    /// as any other.
    mutating func letThrough(_ address: String) { tapped.insert(address) }

    func end(for address: String) -> Date {
        guard let trouble = troubles[address] else { return until }
        return max(trouble.until, until.addingTimeInterval(Self.headStart))
    }

    mutating func failed(_ address: String, isServerAway: Bool = true, at now: Date = Date(), jitter: Double = .random(in: 0.8...1.2)) {
        tapped.remove(address)
        var trouble = troubles[address] ?? Trouble()
        trouble.failures += 1
        // Never longer than the doubling itself, which a caller that asks again waits too.
        trouble.until = now.addingTimeInterval(Self.wait(trouble.failures) * min(1, jitter))
        troubles[address] = trouble
        guard !trouble.isAlone else { return }
        unanswered.insert(address)
        guard unanswered.count > 1 || isServerAway && trouble.failures == 1 else { return }
        failures += 1
        until = now.addingTimeInterval(Self.wait(failures) * jitter)
    }

    mutating func answered(_ address: String) {
        tapped.remove(address)
        failures = 0
        troubles[address] = nil
        unanswered.remove(address)
        for other in unanswered { troubles[other]?.isAlone = true }
        unanswered = []
    }

    mutating func networkBack() { self = RequestPause() }

    private static func wait(_ failures: Int) -> TimeInterval { min(60, pow(2, Double(failures - 1))) }
}
