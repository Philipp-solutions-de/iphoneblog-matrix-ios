import Foundation
import MatrixRustSDK

/// "GIFs aus dem Chat": GIFs members already posted in #one, picked from the app's library
/// (gif-library.md; App/Sources/GIFs). ChatKit adds the + menu entry where the app offers it and
/// sends the picked GIF by its mxc, without uploading it again.
@MainActor
public enum ChatGIFLibrary {
    /// The account's answer: whether a room's composer offers the library (#one rooms and their
    /// threads, never the Blog room). No account: no.
    public static func isOffered(_ roomID: String) -> Bool {
        ChatKitAccount.host?.offersGIFs(roomID: roomID) ?? false
    }

    /// Whether a GIF (by the SHA-256 of its file) needs tags for the library.
    public static func needsTags(_ sha256: String) async -> Bool {
        await ChatKitAccount.host?.gifNeedsTags(sha256: sha256) ?? false
    }
    /// Adds tags to a GIF after it was sent.
    public static func addTags(_ sha256: String, _ tags: [String]) async {
        await ChatKitAccount.host?.tagGIF(sha256: sha256, tags: tags)
    }
    /// "jubeln, facepalm" as tags, or why not (the server's rules).
    public static func parseTags(_ text: String) -> (tags: [String], problem: String?) {
        ChatKitAccount.host?.parseGIFTags(text) ?? ([], nil)
    }

    static let menuTitle = "GIFs aus dem Chat"

    /// The message for a picked GIF: an m.image with the library's mxc, its size and
    /// `image/gif`, as gif-library.md asks; no upload.
    static func content(for gif: ChatGIF) throws -> RoomMessageEventContentWithoutRelation {
        let info = ImageInfo(height: gif.height.map(UInt64.init), width: gif.width.map(UInt64.init),
                             mimetype: "image/gif", size: gif.size.map(UInt64.init),
                             thumbnailInfo: nil, thumbnailSource: nil, blurhash: nil, isAnimated: true)
        let image = ImageMessageContent(filename: gif.filename, caption: nil, formattedCaption: nil,
                                        source: try MediaSource.fromUrl(url: gif.mxc), info: info)
        return try messageEventContentNew(msgtype: .image(content: image))
    }

    /// Sends a picked GIF on the screen's timeline: a room's, or a thread's into the thread. The
    /// list goes to its end, as after a text (ios#688).
    static func send(_ gif: ChatGIF, on controller: TimelineControllerProtocol, timeline: ChatTimelineContextBox, host: ChatKitHost?) {
        Task { @MainActor in
            guard let controller = controller as? TimelineController,
                  let content = try? content(for: gif),
                  case .success = await controller.sendMessageEventContent(content) else {
                host?.showMessage("Das GIF ließ sich nicht senden.")
                return
            }
            timeline.goToEnd()
        }
    }
}

/// A GIF from the library, ready to send.
public struct ChatGIF: Sendable, Equatable {
    public let mxc: String
    public let width: Int?
    public let height: Int?
    public let size: Int?
    public let filename: String

    public init(mxc: String, width: Int?, height: Int?, size: Int?, filename: String = "gif.gif") {
        self.mxc = mxc
        self.width = width
        self.height = height
        self.size = size
        self.filename = filename
    }
}
