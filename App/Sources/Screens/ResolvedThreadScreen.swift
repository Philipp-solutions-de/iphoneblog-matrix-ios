import OSLog
import SwiftUI

/// A thread, opened only on its real root.
///
/// A link, a push or a list can carry the ID of a reply in the thread instead of its root. A
/// thread timeline built on a reply sends its read receipts with that reply as `thread_id`, and
/// Synapse refuses each one with 400 "is not related to thread" (Alex's build, 2026-11-17, nine
/// times in #bugs; ReceiptsUITests). So the route's ID is checked against the server first: an
/// event with an m.thread relation is a reply, and the route moves to its root.
struct ResolvedThreadScreen: View {
    let thread: Router.ThreadRoute
    /// Element's views in "one", ours in "two" (ChatScreens).
    let screens: ChatScreenProviding
    @ObservedObject var session: ChatSession
    @ObservedObject var router: Router
    /// Opened from "Für dich": at the first reply not read yet, briefly tinted (issue 240).
    var atFirstNew = false
    @State private var checked: String?
    /// Whether the reader may name this thread now (ThreadNames' rule): only then the menu.
    @State private var mayRename = false

    var body: some View {
        Group {
            if checked == thread.rootEventID {
                // Element X's own header (the room's coloured letter) gives way to ThreadHeader.
                screens.discussionScreen(roomID: thread.roomID, rootEventID: thread.rootEventID, host: session,
                                         startPostInHeader: false)
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            ThreadHeader(thread: thread, session: session, router: router)
                        }
                        // Only for those who may rename: an item with nothing in it still gets its
                        // own glass circle on iOS 26 and later, and phlp saw an empty round button
                        // (#bugs, 2026-12-04).
                        // Not on the iPad's cards: the round button sat on the card's edge under
                        // the profile picture (Thorsten, 2026-12-10). There the title renames on a
                        // tap and its context menu holds both entries (ThreadHeader).
                        if mayRename, !router.wide {
                            ToolbarItem(placement: .topBarTrailing) {
                                ThreadNameMenu(thread: thread, session: session)
                            }
                        }
                    }
                    .task(id: thread) {
                        mayRename = await session.threadNames.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID)
                    }
                    // A new title can take the right away (a member's first name) or give it.
                    .onReceive(session.threadNames.$names.dropFirst()) { _ in
                        Task { mayRename = await session.threadNames.mayRename(roomID: thread.roomID, rootEventID: thread.rootEventID) }
                    }
            } else {
                ProgressView()
            }
        }
        .task(id: thread) {
            // Right after launch the session may not answer yet: ask again for up to 30 s, then
            // open the thread as it came rather than not at all.
            let log = Logger(subsystem: Brand.bundleID, category: "receipts")
            for attempt in 0..<30 {
                let relation = await session.threadRelation(of: thread.rootEventID, in: thread.roomID)
                log.info("thread check \(attempt, privacy: .public): \(String(describing: relation), privacy: .public)")
                switch relation {
                case .some(.some(let root)) where root != thread.rootEventID:
                    router.correctThread(roomID: thread.roomID, from: thread.rootEventID, to: root)
                    return
                case .some:
                    await focusFirstNew()
                    checked = thread.rootEventID
                    return
                case nil:
                    try? await Task.sleep(for: .seconds(1))
                    if Task.isCancelled { return }
                }
            }
            await focusFirstNew()
            checked = thread.rootEventID
        }
    }

    /// The thread screen opens on the first new reply instead of the read position: Element X
    /// puts it at the top without a scroll animation (it is the opening position, so Reduce
    /// Motion has nothing to calm), tints it once and moves VoiceOver to it. Nothing new: the
    /// thread opens as before. A thread whose new replies all fit at its end stays at the end;
    /// the table cannot scroll further.
    private func focusFirstNew() async {
        guard atFirstNew, !Task.isCancelled,
              let eventID = await screens.firstNewReply(roomID: thread.roomID, rootEventID: thread.rootEventID),
              !Task.isCancelled else { return }
        screens.focus(roomID: thread.roomID, threadRootEventID: thread.rootEventID, eventID: eventID)
    }
}
