import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// How big a photo a member shares may be (#172): at most 1600 px on its long side, JPEG at
/// quality 0.7, about 250–400 KB for a phone photo. One helper for both ways a photo leaves the
/// app: the share extension (SharedImage, which compiles this file too) and the chat's composer
/// (MediaUploadingPreprocessor, patched to call it).
///
/// The picture is turned upright and written anew, so no metadata goes along (no camera location).
/// A PNG stays a PNG (screenshots stay sharp), everything else becomes a JPEG.
public enum PhotoScaling {
    public nonisolated static let maxSide = 1600
    public nonisolated static let jpegQuality = 0.7

    /// The picture upright and no larger than `maxSide`, decoded at that size: a 48 MP photo is
    /// never decoded whole (the share extension has little memory).
    public nonisolated static func scaled(_ source: CGImageSource, maxSide: Int = maxSide) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// The picture written as PNG or as JPEG at `jpegQuality`, without metadata.
    public nonisolated static func encode(_ image: CGImage, png: Bool) -> Data? {
        let out = NSMutableData()
        let type = (png ? UTType.png : UTType.jpeg).identifier as CFString
        guard let destination = CGImageDestinationCreateWithData(out, type, 1, nil) else { return nil }
        let options: [CFString: Any] = png ? [:] : [kCGImageDestinationLossyCompressionQuality: jpegQuality]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { return nil }
        return out as Data
    }

    /// A photo's bytes scaled and written anew: what gets uploaded.
    public nonisolated static func shrink(_ data: Data, png: Bool) -> (data: Data, width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = scaled(source),
              let out = encode(image, png: png) else { return nil }
        return (out, image.width, image.height)
    }
}
