//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The app's read state as ChatKit sees it (ios#412). The app keeps one `ReadState`,
// `(room, thread) → read up to`, from this account's receipts; the thread lists, their badge and
// the timelines' receipts ask and tell it through this seam, and compare no receipts themselves.

import Combine
import Foundation

/// The app's `ReadState`. A thread is `root`, the room's own timeline nil.
@MainActor
public protocol ChatReadStateProviding: AnyObject {
    /// Fires after every change: a sync answer, a receipt sent, one put back.
    var changes: AnyPublisher<Void, Never> { get }
    /// Read up to here: the time of the newest message this account has read there.
    func readUpTo(roomID: String, root: String?) -> Date?
    /// A message of `date` there is unread.
    func isUnread(roomID: String, root: String?, date: Date) -> Bool
    /// The event of the receipt it reads up to there (the newer of its own and the unthreaded
    /// one), where known: where a room opens (ChatReadStart). Call `refresh` first.
    func readEvent(roomID: String, root: String?) -> String?
    /// Reads the receipts the sync has brought; never moves the state back.
    func refresh(roomID: String, root: String?) async
    /// An event's server time already known, so a receipt on it needs no request.
    func noteEventTime(_ eventID: String, _ date: Date)
    /// This device sends a receipt up to `upTo`: read there at once. Call the result if the
    /// receipt failed: it puts the state back, and shows `notice` when there is one.
    func sending(roomID: String, root: String?, upTo: Date) -> ChatReadUndo
}

/// Puts a receipt that failed back; the text for the reader, or nil for none.
public typealias ChatReadUndo = @MainActor (_ notice: String?) -> Void

public enum ChatKitReadState {
    /// Set by the app before any chat screen shows. Without it nothing reads as read.
    @MainActor public static var current: ChatReadStateProviding? {
        didSet { ChatThreadActivity.shared.watchReads() }
    }
}

/// The shim's way to ask, so a missing state reads as nothing read and sends no undo.
@MainActor
enum ChatReads {
    static var state: ChatReadStateProviding? { ChatKitReadState.current }

    static func readUpTo(roomID: String, root: String?) -> Date? {
        state?.readUpTo(roomID: roomID, root: root)
    }

    static func isUnread(roomID: String, root: String?, date: Date) -> Bool {
        state?.isUnread(roomID: roomID, root: root, date: date) ?? true
    }

    static func readEvent(roomID: String, root: String?) -> String? {
        state?.readEvent(roomID: roomID, root: root)
    }

    static func refresh(roomID: String, root: String?) async {
        await state?.refresh(roomID: roomID, root: root)
    }

    static func noteEventTime(_ eventID: String, _ date: Date) {
        state?.noteEventTime(eventID, date)
    }

    static func sending(roomID: String, root: String?, upTo: Date) -> ChatReadUndo {
        if let state { return state.sending(roomID: roomID, root: root, upTo: upTo) }
        return { @MainActor _ in }
    }
}
