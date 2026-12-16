import Foundation
@testable import iphoneblog

// TEMPORARY (ios#391, pin run only): the new API over the old Router, so RouterPlacesTests runs
// against the code before the refactor. Deleted in the refactor commit.

extension Router {
    enum Place: Hashable {
        case room(String)
        case message(roomID: String, eventID: String)
        case thread(ThreadRoute)
        case discussion(rootEventID: String)
    }

    enum Origin { case screen, forYou, outside }

    struct Places: Equatable {
        var chatPath: [ChatRoute] = []
        var foyerSelection: FoyerItem?
        var foyerPath: [ChatRoute] = []
        var foyerThread: ThreadRoute?
        var threadsPath: [ChatRoute] = []
        var threadsSelection: ThreadRoute?
        var mediathekPath: [ChatRoute] = []
        var forYouPath: [ForYouRoute] = []
        var blogPath: [DiscussionRoute] = []
        var searchPath: [SearchRoute] = []
        var mePath: [MePage] = []
    }

    var places: Places {
        get {
            Places(chatPath: chatPath, foyerSelection: foyerSelection, foyerPath: foyerPath, foyerThread: foyerThread,
                   threadsPath: threadsPath, threadsSelection: threadsSelection, mediathekPath: mediathekPath,
                   forYouPath: forYouPath, blogPath: blogPath, searchPath: searchPath, mePath: mePath)
        }
        set {
            chatPath = newValue.chatPath; foyerSelection = newValue.foyerSelection; foyerPath = newValue.foyerPath
            foyerThread = newValue.foyerThread; threadsPath = newValue.threadsPath
            threadsSelection = newValue.threadsSelection; mediathekPath = newValue.mediathekPath
            forYouPath = newValue.forYouPath; blogPath = newValue.blogPath; searchPath = newValue.searchPath
            mePath = newValue.mePath
        }
    }

    func open(_ place: Place, from origin: Origin = .screen) {
        func mention(_ id: String, _ p: MentionsModel.Mention.Place, room: String) -> MentionsModel.Mention {
            MentionsModel.Mention(id: id, roomID: room, place: p, senderID: "@a:x", senderName: "A",
                                  body: "", date: Date(), threadRoot: nil, unread: true)
        }
        switch (place, origin) {
        case (.room(let id), .screen): openRoom(id)
        case (.room(let id), .outside): openRoom(id, outside: true)
        case (.room(let id), .forYou): openRoomFromForYou(id)
        case (.message(let room, let event), .forYou):
            open(mention(event, .channel(roomID: room, threadRoot: nil, name: nil), room: room))
        case (.message(let room, let event), _): openMessage(roomID: room, eventID: event)
        case (.thread(let t), .outside): openThread(roomID: t.roomID, rootEventID: t.rootEventID, outside: true)
        case (.thread(let t), _): openThread(roomID: t.roomID, rootEventID: t.rootEventID)
        case (.discussion(let root), .forYou):
            open(mention("$x", .discussion(rootEventID: root, title: nil), room: blogRoomID ?? ""))
        case (.discussion(let root), _): open(SearchTarget.discussion(rootEventID: root))
        }
    }
}
