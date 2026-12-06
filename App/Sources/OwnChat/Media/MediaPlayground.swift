// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// A debug-only screen to try the media components by hand: launch a Debug build, signed in,
// with the argument -IPHONEBLOG_MEDIA_PLAYGROUND. It uploads a test picture and a test GIF to
// the server and shows them with OwnMediaImage, opens the viewer and the file preview, and
// sends picked photos to the first room through UploadPreview and MediaSender. With
// IPHONEBLOG_MEDIA_THREAD_ROOT set, a second button sends into that event's thread.
// IPHONEBLOG_MEDIA_AUTOSEND sends a photo file by itself (see autoSend()).
// The modifier `.mediaPlayground(client:)` is the one line that hooks it into the app; in a
// Release build it does nothing and the screen is not compiled.

import ImageIO
import MatrixRustSDK
import SwiftUI
import UniformTypeIdentifiers

extension View {
    /// Shows the media playground over this view when the app was launched with
    /// -IPHONEBLOG_MEDIA_PLAYGROUND (Debug builds only).
    @ViewBuilder func mediaPlayground(client: Client) -> some View {
        #if DEBUG
        modifier(MediaPlaygroundHook(client: client))
        #else
        self
        #endif
    }
}

#if DEBUG
private struct MediaPlaygroundHook: ViewModifier {
    let client: Client
    @State private var shows = ProcessInfo.processInfo.arguments.contains(MediaPlayground.launchArgument)

    func body(content: Content) -> some View {
        content.fullScreenCover(isPresented: $shows) {
            MediaPlayground(client: client) { shows = false }
        }
    }
}

struct MediaPlayground: View {
    static let launchArgument = "-IPHONEBLOG_MEDIA_PLAYGROUND"
    @MainActor private static var didAutoSend = false

    let client: Client
    let onClose: () -> Void

    @State private var loader: MediaLoader?
    @State private var picture: (source: MediaSource, size: CGSize)?
    @State private var gif: (source: MediaSource, size: CGSize)?
    @State private var status = "Lädt Testbilder hoch …"
    @State private var viewerItem: MediaViewerItem?
    @State private var fileItem: FilePreviewItem?
    /// The picked attachments; set means the upload preview is open. (`sheet(item:)`, not
    /// `isPresented:`, so the sheet gets this pick and not the state it captured earlier.)
    @State private var batch: PickedBatch?
    @StateObject private var sender = MediaSender()
    @State private var roomName = "–"
    @State private var sentCount = 0
    private let threadRoot = ProcessInfo.processInfo.environment["IPHONEBLOG_MEDIA_THREAD_ROOT"]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text(status).font(Theme.Font.footnote).foregroundStyle(Theme.ink3)
                        .accessibilityIdentifier("playground-status")
                    if let loader, let picture {
                        section("Bild vom Server (tippen: Viewer)") {
                            OwnMediaImage(loader: loader, source: picture.source, pixelSize: picture.size)
                                .onTapGesture {
                                    viewerItem = MediaViewerItem(source: picture.source, filename: "Testbild.jpg",
                                                                 senderName: "Playground", date: .now)
                                }
                                .accessibilityIdentifier("playground-picture")
                        }
                    }
                    if let loader, let gif {
                        section("GIF vom Server") {
                            OwnMediaImage(loader: loader, source: gif.source, pixelSize: gif.size, maxWidth: 160, isAnimated: true)
                                .onTapGesture {
                                    viewerItem = MediaViewerItem(source: gif.source, filename: "Test.gif", senderName: "Playground",
                                                                 date: .now, isAnimated: true)
                                }
                        }
                    }
                    if let picture {
                        section("Datei-Vorschau") {
                            Button("Testbild als Datei öffnen") {
                                fileItem = FilePreviewItem(source: picture.source, filename: "Testbild.jpg")
                            }
                        }
                    }
                    section("Senden an \(roomName)") {
                        AttachmentPicker(onPick: { batch = PickedBatch(items: $0, inThread: nil) }) {
                            Label("Anhang wählen", systemImage: "plus.circle.fill").font(Theme.Font.button)
                        }
                        .accessibilityIdentifier("playground-attach")
                        if threadRoot != nil {
                            AttachmentPicker(onPick: { batch = PickedBatch(items: $0, inThread: threadRoot) }) {
                                Label("Anhang in Thread senden", systemImage: "bubble.left.and.text.bubble.right").font(Theme.Font.button)
                            }
                            .accessibilityIdentifier("playground-attach-thread")
                        }
                        sendState
                    }
                }
                .padding(Theme.Space.page)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .background(Theme.background)
            .navigationTitle("Medien-Playground")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Schließen", action: onClose) } }
        }
        .tint(Theme.teal)
        .task { await setUp() }
        .sheet(item: $batch) { batch in
            UploadPreview(attachments: batch.items, onSend: { items, caption in
                self.batch = nil
                Task { await send(items, caption: caption, inThread: batch.inThread) }
            }, onCancel: { self.batch = nil })
        }
        .modifier(OptionalViewer(item: $viewerItem, fileItem: $fileItem, loader: loader))
    }

    @ViewBuilder private var sendState: some View {
        switch sender.state {
        case .idle: EmptyView()
        case .sending(let fraction):
            if let fraction { ProgressView(value: fraction).tint(Theme.teal) } else { ProgressView("Sendet …") }
        case .sent: Text("Gesendet (\(sentCount))").foregroundStyle(Theme.ink2).accessibilityIdentifier("playground-sent")
        case .failed(let reason): Text("Fehler: \(reason)").foregroundStyle(Theme.coralText)
        case .cancelled: Text("Abgebrochen").foregroundStyle(Theme.ink3)
        }
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(Theme.Font.overline).foregroundStyle(Theme.ink3)
            content()
        }
    }

    private func room() -> Room? {
        if let id = ProcessInfo.processInfo.environment["IPHONEBLOG_TEST_CHANNEL_ROOM"], let room = try? client.getRoom(roomId: id) {
            return room
        }
        return client.rooms().first { $0.membership() == .joined }
    }

    private func setUp() async {
        loader = MediaLoader(client: client)
        if let room = room() { roomName = room.displayName() ?? room.id() }
        do {
            let jpeg = try MediaPreparer.encode(Self.testPicture(), as: .jpeg)
            let url = try await client.uploadMedia(mimeType: "image/jpeg", data: jpeg, progressWatcher: nil)
            picture = (try MediaSource.fromUrl(url: url), CGSize(width: 1200, height: 800))
            let gifData = Self.testGIF()
            let gifURL = try await client.uploadMedia(mimeType: "image/gif", data: gifData, progressWatcher: nil)
            gif = (try MediaSource.fromUrl(url: gifURL), CGSize(width: 120, height: 120))
            status = "Testbilder: \(url)"
        } catch {
            status = "Hochladen fehlgeschlagen: \(error)"
        }
        await autoSend()
    }

    /// IPHONEBLOG_MEDIA_AUTOSEND=<path of a photo>: sends it to the room and, with
    /// IPHONEBLOG_MEDIA_THREAD_ROOT, into that thread, without the system picker (a check
    /// from a script, where UI automation is too slow).
    private func autoSend() async {
        // Once per launch: SwiftUI may run the screen's task again.
        guard !Self.didAutoSend else { return }
        Self.didAutoSend = true
        guard let path = ProcessInfo.processInfo.environment["IPHONEBLOG_MEDIA_AUTOSEND"],
              let data = FileManager.default.contents(atPath: path) else { return }
        let type = UTType(filenameExtension: (path as NSString).pathExtension) ?? .jpeg
        do {
            let room = try await MediaPreparer.prepare(.photo(data: data, type: type), date: .now)
            await send([room], caption: "Playground Raum", inThread: nil)
            if let threadRoot {
                let thread = try await MediaPreparer.prepare(.photo(data: data, type: type), date: .now.addingTimeInterval(1))
                await send([thread], caption: "Playground Thread", inThread: threadRoot)
            }
            status = "Automatisch gesendet: \(sentCount)"
        } catch {
            status = "Automatisch senden fehlgeschlagen: \(error)"
        }
    }

    private func send(_ items: [PreparedMedia], caption: String?, inThread: String?) async {
        guard let room = room(), let timeline = try? await room.timeline() else {
            status = "Kein Raum zum Senden"
            return
        }
        for (index, item) in items.enumerated() {
            try? await sender.send(item, caption: index == 0 ? caption : nil, on: timeline,
                                   inThread: inThread)
            if sender.state == .sent { sentCount += 1 }
        }
    }

    /// A 1200×800 test picture: a teal-to-coral gradient with a grid, so zoom is visible.
    static func testPicture() -> CGImage {
        let size = CGSize(width: 1200, height: 800)
        let renderer = UIGraphicsImageRenderer(size: size, format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        let image = renderer.image { context in
            let colors = [UIColor(red: 0.06, green: 0.49, blue: 0.47, alpha: 1).cgColor, UIColor(red: 0.92, green: 0.41, blue: 0.43, alpha: 1).cgColor]
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors as CFArray, locations: [0, 1])!
            context.cgContext.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            UIColor.white.withAlphaComponent(0.5).setStroke()
            for x in stride(from: 0, through: size.width, by: 50) { context.stroke(CGRect(x: x, y: 0, width: 0.5, height: size.height)) }
            for y in stride(from: 0, through: size.height, by: 50) { context.stroke(CGRect(x: 0, y: y, width: size.width, height: 0.5)) }
            let text = "#two Medien" as NSString
            text.draw(at: CGPoint(x: 60, y: 340), withAttributes: [.font: UIFont.systemFont(ofSize: 96, weight: .bold), .foregroundColor: UIColor.white])
        }
        return image.cgImage!
    }

    /// A 120×120 GIF of four coloured frames.
    static func testGIF() -> Data {
        let out = NSMutableData()
        let destination = CGImageDestinationCreateWithData(out, UTType.gif.identifier as CFString, 4, nil)!
        CGImageDestinationSetProperties(destination, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]] as CFDictionary)
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 120, height: 120), format: { let f = UIGraphicsImageRendererFormat(); f.scale = 1; return f }())
        for color in [UIColor.systemTeal, .systemRed, .systemYellow, .systemGreen] {
            let frame = renderer.image { context in
                color.setFill()
                context.fill(CGRect(x: 0, y: 0, width: 120, height: 120))
            }
            CGImageDestinationAddImage(destination, frame.cgImage!, [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFDelayTime: 0.3]] as CFDictionary)
        }
        CGImageDestinationFinalize(destination)
        return out as Data
    }
}

/// One pick on its way to the upload preview.
private struct PickedBatch: Identifiable {
    let id = UUID()
    let items: [PickedAttachment]
    let inThread: String?
}

/// The viewer and the file preview, once the loader exists.
private struct OptionalViewer: ViewModifier {
    @Binding var item: MediaViewerItem?
    @Binding var fileItem: FilePreviewItem?
    let loader: MediaLoader?

    func body(content: Content) -> some View {
        if let loader {
            content.mediaViewer(item: $item, loader: loader).filePreview(item: $fileItem, loader: loader)
        } else {
            content
        }
    }
}
#endif

#endif
