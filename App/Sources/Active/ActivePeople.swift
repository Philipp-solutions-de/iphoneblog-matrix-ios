//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Who is active right now (hub#237). Our sync carries no presence, so the app asks once a minute, and
// that same request says that this account is active. **Only in front and in use**: behind, or ten
// minutes after the last touch, it says so once and asks nothing more. **Where the server says no there
// is nothing**: no dot, no switch, no request but the question itself, once an hour.

import Foundation
import IBChatKit

@MainActor
final class ActivePeople: ObservableObject {
    struct Host {
        let server: ActivePeopleServer
        /// Nil while the app does not know yet.
        let isMember: @MainActor () -> Bool?
        var now: @MainActor () -> Date = { .now }
        /// Work that may end after the app has gone behind.
        var inBackground: @MainActor (_ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> = { work in Task { await work() } }
    }

    /// The server has the green dot, and has it for this account.
    @Published private(set) var isOn = false
    /// This account's own switch; nil until the server has said.
    @Published private(set) var shows: Bool?

    static let idleAfter: TimeInterval = 600
    /// How long the last answer holds when the next ones fail. The server ends a silent dot after two minutes.
    static let answerHolds: TimeInterval = 150

    private let dots: ChatActive
    private var host: Host?
    private var isInFront = false
    private var usedAt = Date.distantPast
    private var loop: Task<Void, Never>?
    private var leaving: Task<Void, Never>?
    /// The device was reported as active and not yet as gone.
    private var isReported = false

    private var askAt = Date.distantPast
    private var failures = 0
    private var since: String?
    private var known: Set<String> = []
    private var answeredAt = Date.distantPast

    init(dots: ChatActive = .shared) { self.dots = dots }

    func attach(_ host: Host) {
        self.host = host
        if isInFront { start() }
    }

    /// The session is over.
    func stop() {
        loop?.cancel()
        host = nil
        isInFront = false
        turnOff()
    }

    func setInFront(_ inFront: Bool) {
        guard inFront != isInFront else { return }
        isInFront = inFront
        guard let host else { return }
        if inFront { start() } else {
            loop?.cancel()
            leave(host)
            // Nobody looks now, and what was true then is not when the app comes back.
            dots.show([])
        }
    }

    /// A touch or a key. After a pause the next look is now, not in a minute.
    func used() {
        guard let host else { return }
        let wasIdle = isIdle(host)
        usedAt = host.now()
        if wasIdle, isInFront { start() }
    }

    private func isIdle(_ host: Host) -> Bool { host.now().timeIntervalSince(usedAt) >= Self.idleAfter }

    // MARK: Once a minute

    private static let minute: Duration = {
        #if DEBUG
        if let seconds = TestSwitches.value("IPHONEBLOG_ACTIVE_EVERY").flatMap(Double.init) { return .seconds(seconds) }
        #endif
        return .seconds(60)
    }()

    private func start() {
        guard let host else { return }
        usedAt = host.now()
        loop?.cancel()
        loop = Task { [weak self, leaving] in
            // "Gone" from a moment ago must not come after "active".
            await leaving?.value
            while !Task.isCancelled {
                guard let pause = await self?.turn() else { return }
                try? await Task.sleep(for: pause)
            }
        }
    }

    /// One turn, and how long until the next.
    func turn() async -> Duration {
        guard let host else { return Self.minute }
        guard let isMember = host.isMember() else { return .seconds(2) }
        guard isMember else {
            turnOff()
            return Self.minute
        }
        guard !isIdle(host) else {
            leave(host)
            dots.show([])
            return Self.minute
        }
        if host.now() >= askAt { await askSwitch(host) }
        guard isOn, !Task.isCancelled, self.host != nil else { return Self.minute }
        await look(host)
        return Self.minute
    }

    private func askSwitch(_ host: Host) async {
        let answer = await host.server.isOn()
        guard !Task.isCancelled, self.host != nil else { return }
        switch answer {
        case .noAnswer:
            failures += 1
            askAt = host.now().addingTimeInterval(min(900, 60 * pow(2, Double(failures - 1))))
        case .off:
            failures = 0
            turnOff()
            askAt = host.now().addingTimeInterval(3600)
        case .on:
            failures = 0
            askAt = host.now().addingTimeInterval(600)
            await readShows()
            guard !Task.isCancelled, self.host != nil else { return }
            if !isOn { isOn = true }
        }
    }

    private func turnOff() {
        askAt = .distantPast
        since = nil
        known = []
        isReported = false
        if isOn { isOn = false }
        if shows != nil { shows = nil }
        dots.show([])
    }

    private func look(_ host: Host) async {
        // A first answer can be two minutes old, for Synapse repeats an identical question's: the second
        // question brings what has changed since.
        for _ in 0..<(since == nil ? 2 : 1) {
            let says = shows != false
            if says { isReported = true }
            let answer = await host.server.look(since: since, isActive: says)
            guard !Task.isCancelled, self.host != nil else { return }
            switch answer {
            case .answer(let people, let next):
                for (person, isActive) in people {
                    if isActive { known.insert(person) } else { known.remove(person) }
                }
                since = next
                answeredAt = host.now()
            case .startAgain:
                since = nil
                known = []
                return dots.show([])
            case .noAnswer:
                if host.now().timeIntervalSince(answeredAt) >= Self.answerHolds { dots.show([]) }
                return
            }
        }
        dots.show(known)
    }

    private func leave(_ host: Host) {
        guard isReported else { return }
        isReported = false
        leaving = host.inBackground { await host.server.leave() }
    }

    // MARK: The own switch

    /// Another device may have changed it.
    func readShows() async {
        guard let host, let answer = await host.server.shows(), self.host != nil else { return }
        if shows != answer { shows = answer }
    }

    /// False: the server did not take it, and the switch stays where it was.
    func setShows(_ on: Bool) async -> Bool {
        guard let host, await host.server.setShows(on), self.host != nil else { return false }
        shows = on
        // The dot comes with the next look, which is now.
        if on, isInFront { start() }
        return true
    }
}
