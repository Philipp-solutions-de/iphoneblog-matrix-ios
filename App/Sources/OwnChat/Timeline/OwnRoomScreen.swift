import MatrixRustSDK
import SwiftUI

/// A room or a thread on our own views: the timeline and the composer under it.
struct OwnRoomScreen: View {
    @ObservedObject var timeline: OwnTimeline
    let host: ChatHost
    /// A pushed room shows its name in the bar; under the room bar or a thread header it doesn't.
    let showsTitle: Bool
    @State private var roomName = ""

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if timeline.failed {
                    ContentUnavailableView("Der Raum lässt sich nicht öffnen", systemImage: "exclamationmark.bubble")
                } else {
                    OwnTimelineView(timeline: timeline, host: host)
                    if !timeline.isReady { ProgressView() }
                }
            }
            .frame(maxHeight: .infinity)
            OwnComposer(placeholder: placeholder, onSend: { timeline.send(text: $0) })
        }
        .background(Theme.background)
        .navigationTitle(showsTitle ? roomName : "")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: timeline.roomID) {
            let name = (try? host.client.getRoom(roomId: timeline.roomID))??.displayName() ?? ""
            roomName = name.isEmpty || name.hasPrefix("#") ? name : "#" + name
        }
        .onDisappear { timeline.left() }
        #if DEBUG
        // UI tests read how long a sent message took to show (IPHONEBLOG_EXPOSE_ECHO=1): the
        // runner's own queries take seconds on CI, so a stopwatch in the test measures the runner.
        .overlay(alignment: .topLeading) {
            if ProcessInfo.processInfo.environment["IPHONEBLOG_EXPOSE_ECHO"] == "1", let delay = timeline.echoDelay {
                Text("echo=\(Int(delay * 1000))")
                    .font(.system(size: 1)).opacity(0.02)
                    .accessibilityIdentifier("two.debug.echo")
            }
        }
        #endif
    }

    /// As in "one": "Nachricht an #name" in a room, "Antworten…" in a thread.
    private var placeholder: String {
        timeline.threadRootEventID != nil ? "Antworten…" : "Nachricht an \(roomName)"
    }
}
