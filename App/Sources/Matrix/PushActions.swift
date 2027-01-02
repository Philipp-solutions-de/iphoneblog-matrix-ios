import Foundation
import UserNotifications

/// The buttons under a push: "Antworten" (text, so it works by dictation on the Apple Watch,
/// which shows a mirrored push with the iPhone's actions), a quick 👍 and "Gelesen". The
/// notification extension picks the category; the app registers the categories at launch and
/// carries out the action, in the background (PushActionHandler). This part is shared with the
/// extension and holds no SDK code, so unit tests can hold the events it builds.
enum PushActions {
    /// A message from a person: answer, react, mark read.
    static let messageCategory = "message"
    /// A new article from the blog's bot: nothing to answer, only mark read.
    static let articleCategory = "article"

    static let reply = "reply"
    static let react = "react"
    static let markRead = "read"

    /// The quick reaction, as the timeline's first quick reaction.
    static let reactionKey = "👍"

    /// Keys the extension adds to a push's userInfo, beside Sygnal's room_id and event_id.
    static let senderKey = "sender"
    static let threadRootKey = "thread_root"
    /// The event's server time in milliseconds, so the app can tell when a receipt from
    /// elsewhere covers it without asking the server (ReadPushes, ios#417).
    static let eventTimeKey = "event_ts"
    /// True on a push that only tells of a followed place: a later one replaces it (RingsOnce).
    static let followedKey = "followed"
    /// In the push itself: it tells of a request for a direct message (hub#234), an invitation and no
    /// message. No button, no reading: it is answered in the app.
    static let requestKey = "request"

    static func isRequest(_ userInfo: [AnyHashable: Any]) -> Bool {
        switch userInfo[requestKey] {
        case let number as NSNumber: number.boolValue
        case let text as String: text == "true" || text == "1"
        default: false
        }
    }

    static var categories: Set<UNNotificationCategory> {
        // No .foreground: the app does the work in the background and the screen stays as it is.
        // No .authenticationRequired: answering from the lock screen and the watch is the point.
        let answer = UNTextInputNotificationAction(identifier: reply,
                                                   title: "Antworten",
                                                   options: [],
                                                   icon: UNNotificationActionIcon(systemImageName: "arrowshape.turn.up.left"),
                                                   textInputButtonTitle: "Senden",
                                                   textInputPlaceholder: "Nachricht")
        let thumbs = UNNotificationAction(identifier: react,
                                          title: "\(reactionKey) Gefällt mir",
                                          options: [],
                                          icon: UNNotificationActionIcon(systemImageName: "hand.thumbsup"))
        let read = UNNotificationAction(identifier: markRead,
                                        title: "Gelesen",
                                        options: [],
                                        icon: UNNotificationActionIcon(systemImageName: "checkmark"))
        return [UNNotificationCategory(identifier: messageCategory, actions: [answer, thumbs, read],
                                       intentIdentifiers: [], options: []),
                UNNotificationCategory(identifier: articleCategory, actions: [read],
                                       intentIdentifiers: [], options: [])]
    }

    /// The category for a push, once the extension knows who sent it.
    static func category(fromBot: Bool) -> String {
        fromBot ? articleCategory : messageCategory
    }

    /// What a tapped action asks for.
    enum Action: Equatable {
        case reply(String)
        case react
        case markRead
    }

    /// The event the push was about, from its userInfo.
    struct Target: Equatable {
        let roomID: String
        let eventID: String
        /// The thread's root when the event is a thread reply; nil for the main timeline.
        let threadRoot: String?
        /// Who wrote it, so an answer mentions them; nil if the extension could not tell.
        let sender: String?

        init(roomID: String, eventID: String, threadRoot: String? = nil, sender: String? = nil) {
            self.roomID = roomID
            self.eventID = eventID
            // A thread's root is in the main timeline itself.
            self.threadRoot = threadRoot == eventID ? nil : threadRoot
            self.sender = sender
        }

        /// Nil for what is no message: a push without room or event, or for a request.
        init?(userInfo: [AnyHashable: Any]) {
            guard !PushActions.isRequest(userInfo), let room = userInfo["room_id"] as? String, !room.isEmpty,
                  let event = userInfo["event_id"] as? String, !event.isEmpty else { return nil }
            self.init(roomID: room, eventID: event,
                      threadRoot: userInfo[PushActions.threadRootKey] as? String,
                      sender: userInfo[PushActions.senderKey] as? String)
        }
    }

    /// The action behind a button; nil for a tap on the push itself or a dismissal.
    static func action(identifier: String, text: String?) -> Action? {
        switch identifier {
        case reply:
            let trimmed = (text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? nil : .reply(trimmed)
        case react: return .react
        case markRead: return .markRead
        default: return nil
        }
    }

    /// The content of an answer. In a thread it is a thread reply that falls back to a reply to
    /// the pushed event (as Element writes one); in the main timeline a reply to it. It mentions
    /// the sender, so they get a push as for any reply, unless the sender is oneself.
    static func replyContent(_ text: String, to target: Target, me: String?) -> [String: Any] {
        var content: [String: Any] = ["msgtype": "m.text", "body": text]
        let inReplyTo: [String: Any] = ["event_id": target.eventID]
        if let root = target.threadRoot {
            content["m.relates_to"] = ["rel_type": "m.thread",
                                       "event_id": root,
                                       "is_falling_back": true,
                                       "m.in_reply_to": inReplyTo] as [String: Any]
        } else {
            content["m.relates_to"] = ["m.in_reply_to": inReplyTo]
        }
        if let sender = target.sender, sender != me {
            content["m.mentions"] = ["user_ids": [sender]]
        } else {
            content["m.mentions"] = [String: Any]()
        }
        return content
    }

    /// The content of the quick reaction on the pushed event.
    static func reactionContent(to target: Target) -> [String: Any] {
        ["m.relates_to": ["rel_type": "m.annotation", "event_id": target.eventID, "key": reactionKey]]
    }

    /// JSON text for the SDK's raw send, keys sorted so tests can compare it.
    static func json(_ content: [String: Any]) -> String {
        guard let data = try? JSONSerialization.data(withJSONObject: content, options: [.sortedKeys]),
              let text = String(data: data, encoding: .utf8) else { return "{}" }
        return text
    }
}
