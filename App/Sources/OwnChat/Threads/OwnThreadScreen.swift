// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// One thread on #two's views: the start post on top, the replies below it, the composer at the
/// bottom. The timeline is the room's view (`OwnTimelineView`) on a thread-focused timeline
/// (`TimelineFocus.thread`), so its rows, reactions and read receipts are the room's. The app's
/// ThreadHeader sits above it (ResolvedThreadScreen), so it has no title of its own.
///
/// As the web's thread panel: on open the older replies load (up to three pages) so a thread
/// of normal length shows from its start post; the thread counts as seen on open and on close.
struct OwnThreadScreen: View {
    @ObservedObject var timeline: OwnTimeline
    let host: ChatHost
    /// The thread's root event ID (the timeline's focus).
    let rootEventID: String

    /// Pages loaded on open, so the start post is on top for a thread of normal length.
    static let openingPages = 3

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if timeline.failed {
                    ContentUnavailableView("Der Thread lässt sich nicht öffnen", systemImage: "exclamationmark.bubble")
                } else {
                    OwnTimelineView(timeline: timeline, host: host)
                    if !timeline.isReady { ProgressView() }
                }
            }
            .frame(maxHeight: .infinity)
            // two-media: the composer with attachments replaces this line.
            OwnComposer(placeholder: OwnThreadsStyle.replyPlaceholder, onSend: { timeline.send(text: $0) })
        }
        .background(Theme.background)
        .accessibilityIdentifier("two.thread")
        .onAppear { OwnThreads.markSeen(roomID: timeline.roomID, rootEventID: rootEventID) }
        .onDisappear {
            OwnThreads.markSeen(roomID: timeline.roomID, rootEventID: rootEventID)
            timeline.left()
        }
        .task(id: rootEventID) { await loadToStart() }
    }

    /// Older replies until the start post is in, at most `openingPages` pages.
    private func loadToStart() async {
        for _ in 0..<Self.openingPages {
            while !timeline.isReady, !timeline.failed {
                try? await Task.sleep(for: .milliseconds(200))
                if Task.isCancelled { return }
            }
            guard !timeline.reachedStart, !timeline.failed, !Task.isCancelled else { return }
            await timeline.loadOlder()
        }
    }
}

#endif
