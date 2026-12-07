import ImageIO
import UIKit
import UniformTypeIdentifiers

/// One shared picture, ready to upload: scaled by PhotoScaling (at most 1600 px on its long side,
/// JPEG quality 0.7), turned upright and written anew, so no metadata goes along (no camera location). A GIF stays as it is,
/// so it keeps moving; a PNG stays a PNG (screenshots), everything else becomes a JPEG.
struct SharedImage: Identifiable {
    let id = UUID()
    let data: Data
    let mimeType: String
    let fileName: String
    let width: Int
    let height: Int
    let preview: UIImage

    /// GIFs larger than this are written anew like any picture (still, but sendable).
    static let maxGIFBytes = 8 * 1024 * 1024

    static func load(from provider: NSItemProvider) async -> SharedImage? {
        let type = provider.registeredContentTypes.first { $0.conforms(to: .image) } ?? .image
        let data: Data? = await withCheckedContinuation { done in
            _ = provider.loadDataRepresentation(for: type) { data, _ in done.resume(returning: data) }
        }
        guard let data else { return nil }
        return make(data: data, type: type)
    }

    static func make(data: Data, type: UTType) -> SharedImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let preview = PhotoScaling.scaled(source, maxSide: 240) else { return nil }
        if type.conforms(to: .gif), data.count <= maxGIFBytes,
           let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
           let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int {
            return SharedImage(data: data, mimeType: "image/gif", fileName: "Bild.gif", width: width, height: height,
                               preview: UIImage(cgImage: preview))
        }
        let png = type.conforms(to: .png)
        guard let image = PhotoScaling.scaled(source), let out = PhotoScaling.encode(image, png: png) else { return nil }
        return SharedImage(data: out, mimeType: png ? "image/png" : "image/jpeg",
                           fileName: png ? "Bild.png" : "Bild.jpg", width: image.width, height: image.height,
                           preview: UIImage(cgImage: preview))
    }
}
