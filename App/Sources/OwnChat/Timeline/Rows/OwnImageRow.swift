// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// A picture, for now a box of its size with its caption: two-media loads and shows the picture
/// (thumbnail, full screen, GIFs) from `image.url`.
struct OwnImageRow: View {
    let image: OwnImage
    private static let maxWidth: CGFloat = 260
    private static let maxHeight: CGFloat = 320

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.surface)
                .overlay(Image(systemName: "photo").font(.system(size: 28)).foregroundStyle(Theme.ink3))
                .frame(width: size.width, height: size.height)
                .accessibilityLabel(image.isAnimated ? "GIF" : "Bild")
                .accessibilityIdentifier("two.message.image")
            if let caption = image.caption, !caption.isEmpty {
                Text(caption).font(Theme.Font.body).foregroundStyle(Theme.ink)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    /// The picture's own proportions, within the box; a square when it names none.
    private var size: CGSize {
        guard let width = image.width, let height = image.height, width > 0, height > 0 else {
            return CGSize(width: 200, height: 200)
        }
        let scale = min(Self.maxWidth / CGFloat(width), Self.maxHeight / CGFloat(height), 1)
        return CGSize(width: max(CGFloat(width) * scale, 60), height: max(CGFloat(height) * scale, 60))
    }
}

#endif
