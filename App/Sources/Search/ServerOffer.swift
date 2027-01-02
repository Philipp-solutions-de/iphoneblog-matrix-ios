//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only

import Foundation

/// Whether the server has something the app shows only then: the member search with its rules (hub#206), one
/// person's messages (hub#236). Without its rules the directory also finds people who do not want to be
/// found, so **only a clear yes shows anything**: the filter "Mitglieder", the switch under Privatsphäre and
/// "Neue Nachricht". Asked at every start and never kept; until the answer, without one and after a no
/// there is nothing, and no name goes out.
@MainActor
final class ServerOffer {
    enum Word: Equatable {
        case yes, no
        /// No network, a server error or a timeout: what is known since the start stays.
        case noAnswer
    }

    struct Host {
        let ask: () async -> Word
        /// Only members of #one search. Nil while the app does not know yet.
        let isMember: () -> Bool?
        let show: (Bool) -> Void
        var now: () -> Date = { .now }
    }

    /// A long-running app notices this way; an answer to a search does at once (`sayNo`).
    let answerLasts: TimeInterval

    private(set) var isOn = false
    private var host: Host?
    private var askAt = Date.distantPast
    private var failures = 0
    private var loop: Task<Void, Never>?

    init(answerLasts: TimeInterval = 3600) { self.answerLasts = answerLasts }

    func attach(_ host: Host) { self.host = host }

    func setInFront(_ inFront: Bool) {
        loop?.cancel()
        loop = nil
        guard inFront, host != nil else { return }
        // Nobody waits out a pause from before.
        if failures > 0 { (failures, askAt) = (0, .distantPast) }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                guard let pause = await self?.turn() else { return }
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// The session is over.
    func stop() {
        loop?.cancel()
        loop = nil
        turn(on: false)
        host = nil
        (failures, askAt) = (0, .distantPast)
    }

    /// An answer to a search came without the server's word.
    func sayNo() { heard(.no) }

    /// One turn, and how long until the next.
    func turn() async -> Duration {
        guard let host else { return .seconds(60) }
        guard let isMember = host.isMember() else { return .seconds(2) }
        guard isMember else {
            turn(on: false)
            askAt = .distantPast
            return .seconds(60)
        }
        if host.now() >= askAt {
            let word = await host.ask()
            guard !Task.isCancelled, self.host != nil else { return .seconds(60) }
            heard(host.isMember() == true ? word : .no)
        }
        return .seconds(min(60, max(1, askAt.timeIntervalSince(host.now()))))
    }

    private func heard(_ word: Word) {
        guard let host else { return }
        guard word != .noAnswer else {
            failures += 1
            askAt = host.now().addingTimeInterval(min(300, 5 * pow(2, Double(failures - 1))))
            return
        }
        failures = 0
        askAt = host.now().addingTimeInterval(answerLasts)
        turn(on: word == .yes)
    }

    private func turn(on: Bool) {
        guard on != isOn else { return }
        isOn = on
        host?.show(on)
    }
}

extension ChatSession {
    func attachMemberSearch() {
        memberSearch.attach(.init(
            ask: { [weak self] in
                // A search for nothing: it names nobody and finds nobody.
                guard let self, let (data, status) = try? await call("POST", MemberSearch.path, body: try MemberSearch.body("")) else { return .noAnswer }
                return MemberSearch.word(data, status)
            },
            isMember: { [weak self] in
                guard let self, router.membershipKnown else { return nil }
                return router.isMember
            },
            show: { [weak self] in self?.router.hasMemberSearch = $0 }))
    }
}
