//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// **A place rings once, until I look** (hub docs/read-state.md, C74 to C79, C101, C106, C108). A
/// place is a room's own messages or one thread. The server pushes every post that notifies, and
/// the notification extension decides here whether the phone rings for it. A silent push still
/// lies in the list, and takes the place of the earlier one that only told of a followed place.
///
/// **Whether I looked, the server knows**, for every device: its unread count for the place and
/// the room's newest posts, both from one answer. The app group keeps, per place, the post the
/// phone last rang at, moved on with every post silenced since. While that post is unread, the
/// place has rung and nobody looked. The place's unread notifications are its newest N notified
/// posts, so the kept post is unread when no more than N posts stand from it to the end. A post
/// that did not notify counts too: that makes the phone ring once more, never once too few.
///
/// The count alone would not do: "2" is the same whether the first post rang or its push was lost
/// after I had read everything, and whether the second post came later or in the same moment.
///
/// **In doubt it rings.**
enum RingsOnce {
    typealias Place = ReadPushCounts.Timeline

    /// A post in the server's answer. Edits and deleted posts are none.
    struct Post: Equatable {
        let id: String
        /// The thread it answers in; nil in the room itself.
        var root: String?
        var mine = false
        /// It names me or "@alle", or an old client did not say whom it names.
        var namesMe = false
        /// A new article from the blog's bot: every one rings (C106).
        var isArticle = false
    }

    /// The server's answer about the room of the arriving push, all from the same moment.
    struct Answer: Equatable {
        var unread: ReadPushCounts.Counts
        /// The unread ones that mean me by the account's push rules: none while "Erwähnungen und
        /// Antworten" is off (C108).
        var highlights: ReadPushCounts.Counts
        /// The room's newest posts, oldest first, its threads' too.
        var posts: [Post]
    }

    /// The post a place last rang at, and when.
    struct Rang: Codable, Equatable {
        var event: String
        var at: Date
    }

    /// By `key`.
    typealias State = [String: Rang]

    struct Verdict: Equatable {
        var rings: Bool
        /// Only news of a followed place, so a later one may take its place.
        var followed: Bool
        var state: State
    }

    /// How many of the room's posts the extension asks for. With more than these between two posts
    /// of a place, it rings again.
    static let window = 50
    /// How many places the app group keeps, the latest ones.
    static let kept = 100

    static func key(_ place: Place) -> String { "\(place.roomID)|\(place.root ?? "")" }

    /// `place` nil: the push could not be filled, so its thread is unknown. `answer` nil: the
    /// server gave none in time.
    static func verdict(event: String, place: Place?, answer: Answer?, state: State,
                        reportsFollowed: Bool, now: Date = .now) -> Verdict {
        guard let place else { return Verdict(rings: true, followed: false, state: state) }
        let rang = marking(state, place, event, now)
        guard let answer, let post = answer.posts.first(where: { $0.id == event }), post.root == place.root,
              let unread = answer.unread.unread(place), unread > 0 else {
            return Verdict(rings: true, followed: false, state: rang)
        }
        if post.isArticle { return Verdict(rings: true, followed: false, state: state) }
        // The server's own judgement, and the post's: an earlier mention still unread is not this one.
        if post.namesMe, (answer.highlights.unread(place) ?? 0) > 0 {
            return Verdict(rings: true, followed: false, state: rang)
        }
        let hasRung = state[key(place)].map { isUnread($0.event, place, unread: unread, posts: answer.posts) } ?? false
        let rings = reportsFollowed && !hasRung
        // Silent without ever having rung (the switch is off): the next one may ring.
        var silent = state
        silent[key(place)] = nil
        return Verdict(rings: rings, followed: true, state: rings || hasRung ? rang : silent)
    }

    private static func isUnread(_ event: String, _ place: Place, unread: Int, posts: [Post]) -> Bool {
        let there = posts.filter { $0.root == place.root && !$0.mine }
        guard let index = there.firstIndex(where: { $0.id == event }) else { return false }
        return there.count - index <= unread
    }

    private static func marking(_ state: State, _ place: Place, _ event: String, _ now: Date) -> State {
        var state = state
        state[key(place)] = Rang(event: event, at: now)
        guard state.count > kept else { return state }
        return Dictionary(uniqueKeysWithValues: state.sorted { $0.value.at > $1.value.at }.prefix(kept).map { ($0.key, $0.value) })
    }

    /// The delivered pushes the arriving one takes the place of: older ones of the same place that
    /// only told of a followed place. One that means me, an article, or one of unknown time stays.
    static func replaced(_ delivered: [ReadPushCounts.Push], by arriving: ReadPushCounts.Push) -> [String] {
        guard let date = arriving.date else { return [] }
        return delivered.filter { push in
            push.followed && push.id != arriving.id && push.roomID == arriving.roomID && push.threadRoot == arriving.threadRoot
                && push.date.map { $0 <= date } ?? false
        }.map(\.id)
    }

    // MARK: The server's answer

    /// Asks for the room's counts and newest posts; nil without an answer.
    static func ask(homeserver: String, token: String, me: String, roomID: String, timeout: TimeInterval = 5) async -> Answer? {
        guard let path = ReadPushCounts.syncPath(rooms: [roomID], posts: window),
              let request = MatrixREST.request(homeserver: homeserver, path: path, token: token, timeout: timeout),
              let answer = try? await MatrixREST.send(request), answer.status == 200,
              let json = try? JSONSerialization.jsonObject(with: answer.data) as? [String: Any] else { return nil }
        return self.answer(fromSync: json, roomID: roomID, me: me)
    }

    static func answer(fromSync json: [String: Any], roomID: String, me: String) -> Answer {
        let joined = (json["rooms"] as? [String: Any])?["join"] as? [String: Any]
        let timeline = (joined?[roomID] as? [String: Any])?["timeline"] as? [String: Any]
        let events = timeline?["events"] as? [[String: Any]] ?? []
        return Answer(unread: ReadPushCounts.counts(fromSync: json),
                      highlights: ReadPushCounts.counts(fromSync: json, of: "highlight_count"),
                      posts: events.compactMap { post($0, me: me) })
    }

    private static func post(_ event: [String: Any], me: String) -> Post? {
        // A deleted post has no content left.
        guard let id = event["event_id"] as? String, let content = event["content"] as? [String: Any], !content.isEmpty,
              (content["m.relates_to"] as? [String: Any])?["rel_type"] as? String != "m.replace" else { return nil }
        let root = PushText.threadRoot(ofContent: content)
        let mentions = content["m.mentions"] as? [String: Any]
        let namesMe = mentions.map { ($0["user_ids"] as? [String])?.contains(me) == true || $0["room"] as? Bool == true } ?? true
        return Post(id: id, root: root, mine: event["sender"] as? String == me, namesMe: namesMe,
                    isArticle: root == nil && content["de.iphoneblog.article"] != nil)
    }

    // MARK: What the app group keeps

    private static let storageKey = "rangPlaces"

    /// Empty when nothing is there or it cannot be read: then the next post rings.
    static var stored: State {
        get { state(from: UserDefaults(suiteName: Brand.appGroupID)?.data(forKey: storageKey)) }
        set { UserDefaults(suiteName: Brand.appGroupID)?.set(try? JSONEncoder().encode(newValue), forKey: storageKey) }
    }

    static func state(from data: Data?) -> State {
        data.flatMap { try? JSONDecoder().decode(State.self, from: $0) } ?? [:]
    }

    /// The app was in front and showed no banner for this push: the place has not rung.
    static func didNotRing(userInfo: [AnyHashable: Any]) {
        guard let target = PushActions.Target(userInfo: userInfo) else { return }
        stored[key(Place(roomID: target.roomID, root: target.threadRoot))] = nil
    }
}
