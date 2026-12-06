// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// The sheet between picking and sending: the picked photos, videos or files, a caption field
// and the send button. It prepares every attachment while it is open (MediaPreparer), so a
// tap on Senden hands over ready files. The caption goes with the first attachment.

import AVFoundation
import SwiftUI
import UniformTypeIdentifiers

struct UploadPreview: View {
    let attachments: [PickedAttachment]
    /// The words for the caption field's placeholder.
    var captionPlaceholder = "Bildunterschrift"
    /// Called with the prepared attachments in the order picked and the caption (nil when
    /// empty). The sheet does not close itself: the caller dismisses it.
    let onSend: ([PreparedMedia], String?) -> Void
    let onCancel: () -> Void

    @State private var prepared: [Int: PreparedMedia] = [:]
    @State private var failed: Set<Int> = []
    @State private var caption = ""
    @State private var gate = SendGate()
    @FocusState private var captionFocused: Bool

    private var ready: Bool { prepared.count + failed.count == attachments.count && !prepared.isEmpty }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                previews
                captionBar
            }
            .background(Theme.background)
            .navigationTitle(attachments.count == 1 ? "Vorschau" : "\(attachments.count) Anhänge")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Abbrechen", action: onCancel)
                }
            }
        }
        .task { await prepareAll() }
    }

    private var previews: some View {
        TabView {
            ForEach(Array(attachments.enumerated()), id: \.offset) { index, attachment in
                AttachmentThumbnail(attachment: attachment, failed: failed.contains(index))
                    .padding(Theme.Space.page)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: attachments.count > 1 ? .always : .never))
        .indexViewStyle(.page(backgroundDisplayMode: .always))
        .frame(maxHeight: .infinity)
    }

    private var captionBar: some View {
        HStack(alignment: .bottom, spacing: 10) {
            TextField(captionPlaceholder, text: $caption, axis: .vertical)
                .lineLimit(1...5)
                .font(Theme.Font.body)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .focused($captionFocused)
                .accessibilityIdentifier("upload-caption")
            Button {
                // A quick second tap before the caller closes the sheet must not send again.
                guard gate.pass() else { return }
                let items = attachments.indices.compactMap { prepared[$0] }
                let text = caption.trimmingCharacters(in: .whitespacesAndNewlines)
                onSend(items, text.isEmpty ? nil : text)
            } label: {
                ZStack {
                    Circle().fill(ready ? Theme.button : Theme.line)
                    if ready {
                        Image(systemName: "arrow.up").font(.system(size: 17, weight: .bold)).foregroundStyle(.white)
                    } else {
                        ProgressView().tint(.white)
                    }
                }
                .frame(width: 40, height: 40)
            }
            .disabled(!ready || gate.isClosed)
            .accessibilityLabel("Senden")
            .accessibilityIdentifier("upload-send")
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.vertical, 10)
        .background(Theme.background)
        .overlay(alignment: .top) { Theme.line.frame(height: 0.5) }
    }

    private func prepareAll() async {
        for (index, attachment) in attachments.enumerated() where prepared[index] == nil {
            do {
                prepared[index] = try await MediaPreparer.prepare(attachment, date: .now.addingTimeInterval(Double(index)))
            } catch {
                failed.insert(index)
            }
        }
    }
}

/// Lets the send through once: the first `pass()` is true, every later one false.
struct SendGate {
    private(set) var isClosed = false

    mutating func pass() -> Bool {
        guard !isClosed else { return false }
        isClosed = true
        return true
    }
}

/// One attachment as the preview shows it: the picture, the video's first frame, or a file card.
struct AttachmentThumbnail: View {
    let attachment: PickedAttachment
    var failed = false

    @State private var image: UIImage?

    var body: some View {
        Group {
            switch attachment {
            case .photo, .video:
                ZStack {
                    if let image {
                        MediaImageView(image: image, contentMode: .scaleAspectFit)
                    } else {
                        ProgressView()
                    }
                    if case .video = attachment {
                        Image(systemName: "play.circle.fill")
                            .font(.system(size: 52))
                            .foregroundStyle(.white, .black.opacity(0.45))
                    }
                }
            case .file(let url):
                VStack(spacing: 12) {
                    Image(systemName: "doc.fill").font(.system(size: 52)).foregroundStyle(Theme.ink3)
                    Text(url.lastPathComponent).font(Theme.Font.rowTitle).foregroundStyle(Theme.ink).multilineTextAlignment(.center)
                    if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize {
                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                            .font(Theme.Font.footnote).foregroundStyle(Theme.ink3)
                    }
                }
            }
        }
        .overlay(alignment: .bottom) {
            if failed {
                Text("Dieser Anhang kann nicht gesendet werden.")
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.coralText)
                    .padding(8)
                    .background(Theme.surface, in: Capsule())
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task { await loadPreview() }
    }

    private func loadPreview() async {
        switch attachment {
        case .photo(let data, _):
            image = await Task.detached { MediaDecoder.decode(data, maxPixels: 1600) }.value
        case .video(let url):
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 1200, height: 1200)
            if let frame = try? await generator.image(at: .zero).image { image = UIImage(cgImage: frame) }
        case .file:
            break
        }
    }
}

#endif
