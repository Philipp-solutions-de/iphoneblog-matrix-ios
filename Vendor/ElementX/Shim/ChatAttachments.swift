//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Photos waiting above the composer (#233, Kyrios 2026-12-07 and 12-09: "Große Lösung").
// A picked or pasted photo, video or file no longer opens an upload preview: it joins a strip
// of thumbnails above the text field. A tap on a photo opens Markieren, ✕ takes it out, and
// the composer's one Senden sends them with the typed text as the caption, in one post (the
// caption on the first file), in the order the photo and the text came. The upload view model
// does the work it did behind the preview: it prepares the files from the moment they are
// picked, asks for a new GIF's tags and sends with the caption's mentions.

import Combine
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class ChatAttachmentTray: ObservableObject {
    /// The files waiting, in the order they were picked.
    @Published private(set) var urls: [URL] = []
    /// Raised after Markieren, so the thumbnail shows the marked-up photo.
    @Published private(set) var version = 0
    /// Prepares and sends the waiting files: built again whenever the set changes.
    @Published private(set) var upload: MediaUploadPreviewScreenViewModel?

    private let makeUpload: ([URL]) -> MediaUploadPreviewScreenViewModel
    /// Called as the files leave the strip: the list goes to its end, as after a text (ios#688).
    private let onSend: () -> Void
    /// Uploads under way: kept until they report done, then let go.
    private var sending: [ObjectIdentifier: (MediaUploadPreviewScreenViewModel, AnyCancellable)] = [:]

    init(onSend: @escaping () -> Void, makeUpload: @escaping ([URL]) -> MediaUploadPreviewScreenViewModel) {
        self.onSend = onSend
        self.makeUpload = makeUpload
    }

    var hasItems: Bool { !urls.isEmpty }

    func add(_ new: [URL]) {
        guard !new.isEmpty else { return }
        urls += new
        rebuild()
    }

    func remove(_ url: URL) {
        urls.removeAll { $0 == url }
        rebuild()
    }

    /// PencilKit over the photo; Fertig writes the marked-up photo in place of the file.
    func markUp(_ url: URL) {
        guard Self.isPhoto(url), let index = urls.firstIndex(of: url) else { return }
        ChatMarkup.present(imageURL: url) { [weak self] image in
            guard let self, let image, let upload else { return }
            upload.context.send(viewAction: .editedMedia(image: image, index: index))
            version += 1
        }
    }

    /// Sends the files with `caption` (markdown; mentions as links) on the first. False when
    /// nothing went: no files, or a new GIF's tags the server would refuse (the field says why).
    func send(caption: String) -> Bool {
        guard let upload, hasItems else { return false }
        if upload.context.viewState.gifTags.problem != nil {
            upload.context.send(viewAction: .send) // shows the problem, sends nothing
            return false
        }
        upload.context.caption = NSAttributedString(string: caption)
        let id = ObjectIdentifier(upload)
        let done = upload.actions.sink { [weak self] action in
            if case .dismiss = action { self?.sending[id] = nil }
        }
        sending[id] = (upload, done)
        upload.context.send(viewAction: .send)
        urls = []
        self.upload = nil
        onSend()
        return true
    }

    private func rebuild() {
        if let upload, sending[ObjectIdentifier(upload)] == nil { upload.stopProcessing() }
        upload = urls.isEmpty ? nil : makeUpload(urls)
    }

    /// A still photo that Markieren can draw on: not a GIF, a video or a file.
    nonisolated static func isPhoto(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return type.conforms(to: .image) && !type.conforms(to: .gif)
    }
}

// MARK: - The strip

extension EnvironmentValues {
    /// The screen's tray; the composer shows its strip above the text field.
    @Entry var chatAttachmentTray: ChatAttachmentTray?
}

/// Above the text field, when something waits: the thumbnails, and a new GIF's tag field.
struct ChatAttachmentStripSlot: View {
    @Environment(\.chatAttachmentTray) private var tray

    var body: some View {
        if let tray { ChatAttachmentStrip(tray: tray) }
    }
}

struct ChatAttachmentStrip: View {
    @ObservedObject var tray: ChatAttachmentTray

    var body: some View {
        if tray.hasItems {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(tray.urls, id: \.self) { url in
                            ChatAttachmentThumbnail(url: url, version: tray.version,
                                                    open: { tray.markUp(url) },
                                                    remove: { withAnimation(.easeOut(duration: 0.15)) { tray.remove(url) } })
                        }
                    }
                    .padding(.horizontal, 2)
                    .padding(.top, 6)
                }
                if let upload = tray.upload {
                    ChatGIFTagField(model: upload.context.viewState.gifTags) { }
                }
            }
            .padding(.top, 4)
            // A container of its own: on a plain stack the id would pass down to the tag field.
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("composer.attachments")
        }
    }
}

private struct ChatAttachmentThumbnail: View {
    let url: URL
    let version: Int
    let open: () -> Void
    let remove: () -> Void

    private static let side: CGFloat = 64

    var body: some View {
        Button(action: open) {
            content
                .frame(width: Self.side, height: Self.side)
                .clipShape(RoundedRectangle(cornerRadius: 10))
                .overlay(RoundedRectangle(cornerRadius: 10).stroke(.compound.borderInteractiveSecondary, lineWidth: 0.5))
        }
        .buttonStyle(.plain)
        .disabled(!ChatAttachmentTray.isPhoto(url))
        .accessibilityLabel(ChatAttachmentTray.isPhoto(url) ? "Foto, markieren" : url.lastPathComponent)
        .accessibilityIdentifier("composer.attachment")
        .overlay(alignment: .topTrailing) {
            Button(action: remove) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 20))
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, .black.opacity(0.65))
            }
            .buttonStyle(.plain)
            .offset(x: 6, y: -6)
            .accessibilityLabel("Entfernen")
            .accessibilityIdentifier("composer.attachment.remove")
        }
    }

    @ViewBuilder private var content: some View {
        if let image = thumbnail {
            Image(uiImage: image).resizable().scaledToFill()
        } else {
            ZStack {
                Color.compound.bgSubtleSecondary
                Image(systemName: isVideo ? "play.rectangle.fill" : "doc.fill")
                    .font(.system(size: 24))
                    .foregroundStyle(.compound.iconSecondary)
            }
        }
    }

    private var isVideo: Bool {
        UTType(filenameExtension: url.pathExtension)?.conforms(to: .movie) ?? false
    }

    /// The photo itself, read again after Markieren (`version`); a GIF shows its first frame.
    private var thumbnail: UIImage? {
        _ = version
        guard UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) ?? false,
              let image = UIImage(contentsOfFile: url.path) else { return nil }
        return image.preparingThumbnail(of: CGSize(width: Self.side * 3, height: Self.side * 3)) ?? image
    }
}
