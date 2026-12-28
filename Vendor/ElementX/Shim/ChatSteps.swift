//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// How much a room or a thread matters to the reader (concept "Punkt, Zahl, Stumm", Thorsten,
// 2026-12-24): Stumm shows nothing, Normal a dot, Folgen a number and one notification until the
// reader looks. Being meant (a mention, an answer) counts and rings on all three, unless the reader
// turned "Erwähnungen und Antworten" off (`mentionsOn`).
//
// The app reads and writes the account's push rules and hands the result in here; the menus, the
// swipes, the thread's header and "Ich" all read and set the steps through this one object.

import Combine
import Foundation

public nonisolated enum ChatStep: String, CaseIterable, Sendable {
    case muted, normal, followed

    public var title: String {
        switch self {
        case .muted: "Stumm"
        case .normal: "Normal"
        case .followed: "Folgen"
        }
    }

    public var symbol: String {
        switch self {
        case .muted: "bell.slash"
        case .normal: "bell"
        case .followed: "bell.badge"
        }
    }

    /// The other two steps in a swipe, the long swipe's first: Stumm, or Normal for a muted one.
    public static func swipeOrder(from step: ChatStep) -> [ChatStep] {
        switch step {
        case .muted: [.normal, .followed]
        case .normal: [.muted, .followed]
        case .followed: [.muted, .normal]
        }
    }
}

@MainActor
public final class ChatSteps: ObservableObject {
    public static let shared = ChatSteps()

    /// What the account has chosen. A room or thread without an entry is on Normal.
    public nonisolated struct Settings: Equatable, Sendable {
        public var rooms: [String: ChatStep]
        /// Each thread's own step, by `ChatSteps.key`.
        public var threads: [String: ChatStep]
        /// The threads the reader let back in while their room is muted.
        public var lifted: Set<String>
        /// The one switch under "Ich": whether this phone reports what the reader
        /// follows; each device has its own.
        public var reportsFollowed: Bool
        /// "Erwähnungen und Antworten" under "Ich", as the server's rules have it: off, being meant
        /// does not ring. The switch itself writes through the app's NotificationPrefs.
        public var mentionsOn: Bool

        public init(rooms: [String: ChatStep] = [:], threads: [String: ChatStep] = [:], lifted: Set<String> = [],
                    reportsFollowed: Bool = true, mentionsOn: Bool = true) {
            self.rooms = rooms
            self.threads = threads
            self.lifted = lifted
            self.reportsFollowed = reportsFollowed
            self.mentionsOn = mentionsOn
        }

        public func room(_ roomID: String) -> ChatStep { rooms[roomID] ?? .normal }

        /// The step that counts for a thread. Only muting reaches from a room into its threads:
        /// a muted room mutes each of them, until the reader picks another step on one.
        public func thread(roomID: String, root: String) -> ThreadStep {
            let key = ChatSteps.key(roomID, root)
            if room(roomID) == .muted, !lifted.contains(key) { return ThreadStep(step: .muted, throughRoom: true) }
            return ThreadStep(step: threads[key] ?? .normal, throughRoom: false)
        }

        /// Muting a room mutes every thread of it, those let back in before too; a room that is
        /// not muted has nothing to let back in. The threads' own steps stay as they were.
        public mutating func setRoom(_ roomID: String, to step: ChatStep) {
            lifted = lifted.filter { !$0.hasPrefix(roomID + "|") }
            rooms[roomID] = step == .normal ? nil : step
        }

        /// In a muted room any other step lets the thread back in, and Stumm sends it back to
        /// what the room says, its own step kept for the day the room is no longer muted.
        public mutating func setThread(roomID: String, root: String, to step: ChatStep) {
            let key = ChatSteps.key(roomID, root)
            if room(roomID) == .muted {
                if step == .muted {
                    lifted.remove(key)
                    return
                }
                lifted.insert(key)
            }
            threads[key] = step == .normal ? nil : step
        }
    }

    public nonisolated struct ThreadStep: Equatable, Sendable {
        public let step: ChatStep
        /// The room is muted, and the thread with it.
        public let throughRoom: Bool

        public init(step: ChatStep, throughRoom: Bool) {
            self.step = step
            self.throughRoom = throughRoom
        }

        /// Where the thread stands in "Threads", which lists every thread of every room except a
        /// muted room's (Thorsten, 2026-12-24). A thread muted by itself is folded away at the
        /// end. While someone means the reader in it, or the reader marked it "ungelesen", either
        /// stands with the others.
        public func place(needsReader: Bool) -> ListPlace {
            guard step == .muted, !needsReader else { return .listed }
            return throughRoom ? .left : .folded
        }
    }

    public nonisolated enum ListPlace: Equatable, Sendable {
        case listed, folded
        /// Not in the list at all.
        case left
    }

    public struct Actions {
        /// `isUndo`: "Rückgängig" right after muting. Nothing is read then, unlike on any other way
        /// off Stumm (C61).
        public var setRoom: (_ roomID: String, _ step: ChatStep, _ isUndo: Bool) -> Void
        public var setThread: (_ roomID: String, _ root: String, _ step: ChatStep, _ isUndo: Bool) -> Void
        public var setReportsFollowed: (_ on: Bool) -> Void
        /// Whether this is a conversation of two. The one who writes the step says so, not
        /// `ChatConversations`, which knows a new one only once the room list has it: a conversation
        /// muted before that would never be read.
        public var isConversation: (_ roomID: String) -> Bool
        /// A conversation of two was set to Stumm, and "Rückgängig" is no longer on offer.
        public var conversationStaysMuted: (_ roomID: String) -> Void
        /// The way back to what the account had before its first step; nil: nothing was saved, or
        /// it is already back, and "Ich" has no row for it.
        public var restoreEarlier: (() -> Void)?

        public init(setRoom: @escaping (String, ChatStep, Bool) -> Void, setThread: @escaping (String, String, ChatStep, Bool) -> Void,
                    setReportsFollowed: @escaping (Bool) -> Void, isConversation: @escaping (String) -> Bool = { _ in false },
                    conversationStaysMuted: @escaping (String) -> Void = { _ in },
                    restoreEarlier: (() -> Void)? = nil) {
            self.setRoom = setRoom
            self.setThread = setThread
            self.setReportsFollowed = setReportsFollowed
            self.isConversation = isConversation
            self.conversationStaysMuted = conversationStaysMuted
            self.restoreEarlier = restoreEarlier
        }
    }

    /// Nil until the account's settings are read: the controls are greyed out rather than wrong.
    @Published public var settings: Settings?
    /// Nil while no account is signed in. A choice shows in `settings` at once.
    @Published public var actions: Actions?

    private let notice: ChatStepNotice
    /// Takes the thread's pin away and returns what puts it back; nil without a pin.
    var dropPin: (_ roomID: String, _ root: String) -> (() -> Void)? = { ChatThreadPins.shared.drop(roomID: $0, rootEventID: $1) }

    public init(notice: ChatStepNotice = .shared) { self.notice = notice }

    /// What every control calls when the reader picks a step. Stumm says so, with "Rückgängig"
    /// back to the step before. Nothing while the settings are not read or no account is there.
    public func choose(_ step: ChatStep, roomID: String) {
        guard let before = room(roomID), before != step, let set = actions?.setRoom else { return }
        notice.dismiss()
        set(roomID, step, false)
        guard step == .muted else { return }
        guard actions?.isConversation(roomID) == true else { return notice.didMute(ChatStepNotice.roomText, undo: { set(roomID, before, true) }) }
        notice.didMute(ChatStepNotice.conversationText, undo: { set(roomID, before, true) },
                       stands: { [weak self] in self?.actions?.conversationStaysMuted(roomID) })
    }

    public func choose(_ step: ChatStep, roomID: String, root: String) {
        guard let before = thread(roomID: roomID, root: root)?.step, before != step, let set = actions?.setThread else { return }
        notice.dismiss()
        set(roomID, root, step, false)
        guard step == .muted else { return }
        // Muted by itself, a thread lies under "Stumm" and nowhere else. In a muted room it keeps its
        // pin, which shows again with the room.
        let repin = room(roomID) == .muted ? nil : dropPin(roomID, root)
        notice.didMute(ChatStepNotice.threadText) {
            set(roomID, root, before, true)
            repin?()
        }
    }

    public nonisolated static func key(_ roomID: String, _ root: String) -> String { "\(roomID)|\(root)" }

    public func room(_ roomID: String) -> ChatStep? { settings?.room(roomID) }
    public func thread(roomID: String, root: String) -> ThreadStep? { settings?.thread(roomID: roomID, root: root) }

    /// The sign-out: nothing of the last account's stays.
    public func reset() {
        settings = nil
        actions = nil
        notice.dismiss()
    }
}
