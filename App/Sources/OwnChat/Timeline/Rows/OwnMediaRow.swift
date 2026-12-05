import SwiftUI

/// A picture, GIF, sticker or video in a row, through two-media's `OwnMediaImage` (its frame is
/// reserved before it loads, so the list does not jump). A tap opens the full-screen viewer; a
/// video opens in the file preview, which plays it. A caption sits under it.
struct OwnMediaRow: View {
    let media: OwnMedia
    let loader: MediaLoader?
    let openImage: () -> Void
    let openVideo: () -> Void

    private static let maxWidth: CGFloat = 280
    private static let maxHeight: CGFloat = 360

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: media.kind == .video ? openVideo : openImage) {
                picture
                    .overlay {
                        if media.kind == .video {
                            Image(systemName: "play.circle.fill")
                                .font(.system(size: 44))
                                .symbolRenderingMode(.palette)
                                .foregroundStyle(.white, .black.opacity(0.45))
                        }
                    }
                    .overlay(alignment: .bottomTrailing) {
                        if let duration = media.duration, media.kind == .video {
                            Text(Duration.seconds(duration).formatted(.time(pattern: .minuteSecond)))
                                .font(.system(size: 12, weight: .semibold).monospacedDigit())
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6).padding(.vertical, 2)
                                .background(.black.opacity(0.5), in: Capsule())
                                .padding(8)
                        }
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(label)
            .accessibilityIdentifier("two.message.media")
            if let caption = media.caption {
                OwnTextRow(text: caption, style: .normal, senderName: "")
            }
        }
    }

    @ViewBuilder
    private var picture: some View {
        let pixels = media.width.flatMap { w in media.height.map { CGSize(width: w, height: $0) } }
        if let loader {
            // A video shows its thumbnail; a picture its own thumbnail, then itself.
            OwnMediaImage(loader: loader, source: media.kind == .video ? (media.thumbnail ?? media.source) : media.source,
                          thumbnail: media.kind == .video ? nil : media.thumbnail, pixelSize: pixels,
                          maxWidth: Self.maxWidth, maxHeight: media.kind == .sticker ? 160 : Self.maxHeight,
                          isAnimated: media.isAnimated)
        } else {
            let size = MediaSizing.displaySize(width: pixels.map { $0.width }, height: pixels.map { $0.height },
                                               maxWidth: Self.maxWidth, maxHeight: Self.maxHeight)
            RoundedRectangle(cornerRadius: Theme.Size.corner, style: .continuous)
                .fill(Theme.surface)
                .frame(width: size.width, height: size.height)
        }
    }

    private var label: String {
        switch media.kind {
        case .video: "Video"
        case .sticker: "Sticker"
        case .image: media.isAnimated ? "GIF" : "Bild"
        }
    }
}
