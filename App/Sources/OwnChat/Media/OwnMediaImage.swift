// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// One picture in a #two timeline row: placeholder, then the thumbnail, then the full image.
// It reserves its frame from the size in the event before anything loads, so the list never
// jumps when the picture arrives. Animated GIFs play; with Reduce Motion they show their first
// frame.

import MatrixRustSDK
import SwiftUI
import UIKit

/// Frame sizes for media in a row.
enum MediaSizing {
    /// The shortest side a picture gets on screen, so a long thin one stays tappable.
    static let minSide: CGFloat = 60
    /// The size a picture gets without one in its event: a 4:3 box.
    static let fallbackRatio: CGFloat = 4.0 / 3.0

    /// The display size of a `width`×`height` picture (pixels, from the event) fitting
    /// `maxWidth` and `maxHeight`, keeping its aspect ratio. Never upscales past the picture's
    /// own size in points at 1x, never below `minSide`. Missing or zero sizes give a 4:3 box.
    static func displaySize(width: CGFloat?, height: CGFloat?, maxWidth: CGFloat, maxHeight: CGFloat) -> CGSize {
        guard let width, let height, width > 0, height > 0 else {
            let w = min(maxWidth, maxHeight * fallbackRatio)
            return CGSize(width: w.rounded(), height: (w / fallbackRatio).rounded())
        }
        let scale = min(1, maxWidth / width, maxHeight / height)
        var size = CGSize(width: width * scale, height: height * scale)
        // Keep tiny or thin pictures visible: grow the short side to minSide, capped by the box.
        size.width = min(max(size.width, minSide), maxWidth)
        size.height = min(max(size.height, minSide), maxHeight)
        return CGSize(width: size.width.rounded(), height: size.height.rounded())
    }

    /// The pixel size to ask the server's thumbnail for: the display size at the screen scale.
    static func thumbnailPixels(for display: CGSize, scale: CGFloat) -> CGSize {
        let longest = max(display.width, display.height) * scale
        let cap = MediaLoader.rowPixels
        let factor = longest > cap ? cap / longest : 1
        return CGSize(width: (display.width * scale * factor).rounded(), height: (display.height * scale * factor).rounded())
    }
}

/// One picture for a timeline row.
struct OwnMediaImage: View {
    let loader: MediaLoader
    let source: MediaSource
    var thumbnail: MediaSource?
    /// The picture's size in pixels from the event (`ImageInfo.width`/`height`), if any.
    var pixelSize: CGSize?
    var maxWidth: CGFloat = 280
    var maxHeight: CGFloat = 360
    var cornerRadius: CGFloat = Theme.Size.corner
    /// An animated GIF (`ImageInfo.isAnimated` or mimetype image/gif): it loads the original,
    /// since a server thumbnail is a still.
    var isAnimated = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.displayScale) private var displayScale
    @State private var image: UIImage?
    @State private var showsFull = false
    @State private var failed = false

    private var display: CGSize {
        MediaSizing.displaySize(width: pixelSize?.width, height: pixelSize?.height, maxWidth: maxWidth, maxHeight: maxHeight)
    }

    var body: some View {
        ZStack {
            Theme.surface
            if let image {
                MediaImageView(image: image, animate: isAnimated && !reduceMotion)
                    .transition(.opacity)
            } else if failed {
                Image(systemName: "photo")
                    .font(.system(size: 28))
                    .foregroundStyle(Theme.ink3)
            } else {
                ProgressView().tint(Theme.ink3)
            }
        }
        .frame(width: display.width, height: display.height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .accessibilityElement()
        .accessibilityLabel(isAnimated ? "GIF" : "Bild")
        .accessibilityAddTraits(.isImage)
        .task(id: "\(source.url())|\(reduceMotion)") { await load() }
    }

    private func load() async {
        let pixels = MediaSizing.thumbnailPixels(for: display, scale: displayScale)
        let animate = isAnimated && !reduceMotion
        // Already decoded: no placeholder flash on scroll back.
        if let ready = loader.cachedImage(for: source, maxPixels: MediaLoader.rowPixels, animate: animate) {
            image = ready
            return
        }
        // A still picture: the server's thumbnail first (or the event's own one).
        if !animate {
            if let thumbnail, let small = try? await loader.image(for: thumbnail, maxPixels: MediaLoader.rowPixels) {
                withAnimation(.easeOut(duration: 0.15)) { image = small }
            } else if let small = try? await loader.image(for: source, thumbnail: pixels, maxPixels: MediaLoader.rowPixels) {
                withAnimation(.easeOut(duration: 0.15)) { image = small }
            }
        }
        // Then the original, decoded at row size; for a GIF the only step.
        if let full = try? await loader.image(for: source, maxPixels: MediaLoader.rowPixels, animate: animate) {
            if image == nil {
                withAnimation(.easeOut(duration: 0.15)) { image = full }
            } else {
                image = full
            }
        } else if image == nil {
            failed = true
        }
    }
}

/// A UIImageView in SwiftUI, so animated UIImages play (SwiftUI's Image shows one frame).
struct MediaImageView: UIViewRepresentable {
    let image: UIImage
    var animate = true
    var contentMode: UIView.ContentMode = .scaleAspectFill

    func makeUIView(context: Context) -> UIImageView {
        let view = UIImageView()
        view.clipsToBounds = true
        view.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        view.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        view.setContentHuggingPriority(.defaultLow, for: .horizontal)
        view.setContentHuggingPriority(.defaultLow, for: .vertical)
        return view
    }

    func updateUIView(_ view: UIImageView, context: Context) {
        view.contentMode = contentMode
        let shown = animate ? image : (image.images?.first ?? image)
        if view.image !== shown { view.image = shown }
    }
}

#endif
