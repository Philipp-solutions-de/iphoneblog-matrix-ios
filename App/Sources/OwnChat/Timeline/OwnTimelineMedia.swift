import Foundation

/// The one `MediaLoader` our rows use for the signed-in account (OwnChat/Media/README.md: one
/// per session). A new account gets a new loader, so nothing of the last one is shown.
@MainActor
enum OwnTimelineMedia {
    private static var current: (userID: String, loader: MediaLoader)?

    static func loader(for host: ChatHost) -> MediaLoader {
        if let current, current.userID == host.userID { return current.loader }
        current?.loader.clear()
        let loader = MediaLoader(client: host.client)
        current = (host.userID, loader)
        return loader
    }
}

/// What a tap on a picture, video or file opens: the viewer or the file preview.
enum OwnMediaOpen: Identifiable {
    case viewer(MediaViewerItem)
    case file(FilePreviewItem)

    var id: String {
        switch self {
        case .viewer(let item): "viewer|" + item.id
        case .file(let item): "file|" + item.id
        }
    }
}
