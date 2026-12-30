//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **Aufholen, wired to this account** (hub#202): which rooms the stack goes through, where its
// texts come from, and "Gelesen", which goes out as every other reading does (ReadSender).

import Foundation
import IBChatKit

extension ChatSession {
    /// What the stack goes through: the #one rooms, as the hub lists them, and the threads of every
    /// other room that "Threads" counts, the comments under articles above all (C49). Left out, they
    /// marked "Threads" while "Aufholen" said there was nothing (hub#242).
    var catchUpPlaces: CatchUpGroups.Places {
        let rooms = oneRooms.filter { !$0.locked }.map(\.id)
        return .init(rooms: rooms, threadsOf: isOneMember ? (threadsRoomIDs ?? []).subtracting(rooms) : [])
    }

    func makeCatchUpLoader() -> CatchUpLoader {
        CatchUpLoader(api: { [weak self] method, path in
            guard let self else { throw CancellationError() }
            return try await api(method, path)
        }, store: .shared, name: { [weak self] userID in
            guard let self else { return PushText.localPart(userID) }
            return await mentions.name(of: userID, session: self)
        }, title: { [weak self] roomID, root in
            root.flatMap { self?.forYou.threadNames[roomID + "|" + $0] }
        }, roomName: { [weak self] roomID in
            self?.oneRooms.first { $0.id == roomID }?.name ?? self?.rooms.rooms.first { $0.id == roomID }?.name ?? ""
        }, blocked: { [weak self] in
            Set((try? await self?.client.ignoredUsers()) ?? [])
        }, me: userID)
    }

    /// "Gelesen" on a card: up to the newest post the card showed, never one that arrived since
    /// (hub#202). A card that did not load reads up to the newest post known when the stack
    /// opened. A thread as if read to there in it (C37), a room's own posts likewise, and its
    /// threads keep their own news (C12, C13).
    func catchUpRead(_ group: CatchUpGroup, card: CatchUpCard?) {
        // Up to the newest post the card showed, never one that came since (C56). A card there only
        // for "ungelesen" (C40) has nothing new: its newest post shown, already read, takes the mark.
        let target: (id: String, date: Date)?
        if let card {
            target = (card.newest ?? card.before.last).map { ($0.id, $0.date) }
        } else {
            target = group.newestID.map { ($0, group.newest) }
        }
        // A thread's start belongs to the room: read there it would leave the thread's mark.
        guard let target, target.id != group.root else {
            if let root = group.root {
                Task { await threadMarks.set(roomID: group.roomID, root: root, marked: false) }
            } else {
                Task { [weak self] in
                    do { try await self?.roomMarks.set(group.roomID, marked: false) } catch {
                        self?.router.notice = "Das ließ sich gerade nicht als gelesen markieren."
                    }
                }
            }
            return
        }
        // A marking by hand: what the server does not take comes back, with a notice (C41).
        Task { await news.sender.read(.marked(target.id, root: group.root), roomID: group.roomID, date: target.date) }
    }
}
