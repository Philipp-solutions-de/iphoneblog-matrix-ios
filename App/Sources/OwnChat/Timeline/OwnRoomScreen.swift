import MatrixRustSDK
import SwiftUI
import UIKit

/// A room or a thread on our own views: the timeline and the composer under it, and what a row
/// opens over them (the message menu, the reaction picker, the viewer, the file preview).
struct OwnRoomScreen: View {
    @ObservedObject var timeline: OwnTimeline
    let host: ChatHost
    /// A pushed room shows its name in the bar; under the room bar or a thread header it doesn't.
    let showsTitle: Bool
    @State private var roomName = ""
    @State private var menu: OwnMessageTarget?
    @State private var picker: OwnMessageTarget?
    @State private var media: OwnMediaOpen?

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                if timeline.failed {
                    ContentUnavailableView("Der Raum lässt sich nicht öffnen", systemImage: "exclamationmark.bubble")
                } else {
                    OwnTimelineView(timeline: timeline, host: host, present: presenter)
                    if !timeline.isReady { ProgressView() }
                }
            }
            .frame(maxHeight: .infinity)
            OwnComposerBar(timeline: timeline, host: host, placeholder: placeholder)
        }
        .background(Theme.background)
        .navigationTitle(showsTitle ? roomName : "")
        .navigationBarTitleDisplayMode(.inline)
        .task(id: timeline.roomID) {
            let name = (try? host.client.getRoom(roomId: timeline.roomID))??.displayName() ?? ""
            roomName = name.isEmpty || name.hasPrefix("#") ? name : "#" + name
        }
        .onDisappear { timeline.left() }
        .sheet(item: $menu) { target in
            OwnMessageMenu(
                message: target.message, inThread: timeline.threadRootEventID != nil,
                react: { timeline.toggleReaction($0, on: target.message) },
                moreReactions: { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { picker = target } },
                reply: { timeline.compose(.reply, to: target.message) },
                openThread: { if let eventID = target.message.eventID { OwnTimeline.openThread(eventID, in: timeline, host: host) } },
                edit: { timeline.compose(.edit, to: target.message) },
                copy: {
                    UIPasteboard.general.string = OwnMessageMenu.copyText(target.message)
                    host.showMessage("Kopiert")
                },
                delete: { timeline.delete(target.message) })
        }
        .sheet(item: $picker) { target in
            OwnReactionPicker(mine: Set(target.message.reactions.filter(\.isMine).map(\.key))) {
                timeline.toggleReaction($0, on: target.message)
            }
        }
        .fullScreenCover(item: $media) { open in
            let loader = OwnTimelineMedia.loader(for: host)
            switch open {
            case .viewer(let item): MediaViewer(loader: loader, item: item) { media = nil }
            case .file(let item): FilePreview(loader: loader, item: item) { media = nil }
            }
        }
    }

    private var presenter: OwnRowPresenter {
        OwnRowPresenter(
            showMenu: { menu = OwnMessageTarget(message: $0) },
            showReactionPicker: { picker = OwnMessageTarget(message: $0) },
            openMedia: { media = $0 })
    }

    /// As in "one": "Nachricht an #name" in a room, "Antworten…" in a thread.
    private var placeholder: String {
        timeline.threadRootEventID != nil ? "Antworten…" : "Nachricht an \(roomName)"
    }
}

/// A message a sheet is about.
struct OwnMessageTarget: Identifiable {
    let id = UUID()
    let message: OwnMessage
}
