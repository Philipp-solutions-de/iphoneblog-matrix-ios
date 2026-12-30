import Foundation

#if DIRECT_MESSAGES
/// A request that is answered, taken back or lapsed takes its notification along (ios#659), on every
/// device of the account as soon as the app runs there. An invitation has no read receipt, so
/// ReadPushes leaves these alone.
enum RequestPushes {
    /// `open`: the requests the server just named, without the declined ones.
    @MainActor
    static func sweep(open: Set<String>, shelf: PushShelf) async {
        let done = await shelf.delivered().filter { push in
            guard PushActions.isRequest(push.userInfo) else { return false }
            guard let room = push.userInfo["room_id"] as? String else { return open.isEmpty }
            return !open.contains(room)
        }
        if !done.isEmpty { shelf.remove(done.map(\.id)) }
    }
}
#endif
