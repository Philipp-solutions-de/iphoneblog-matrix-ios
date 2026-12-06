// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// Getting picked media ready to send, the way the share extension does it (SharedImage):
// - pictures at most 2560 px on the long side, turned upright and written anew, so no
//   metadata goes along (no camera location); HEIC and everything else become JPEG, a PNG
//   stays a PNG, a GIF up to 8 MB stays as it is so it keeps moving;
// - videos exported to MP4 at no more than 1080p, without metadata;
// - pictures and videos get a JPEG thumbnail (800 px) and a blurhash;
// - files go as they are.
// Everything is written to a file in the temporary folder and sent from there.

import AVFoundation
import ImageIO
import UIKit
import UniformTypeIdentifiers

/// One attachment, ready for `MediaSender`.
struct PreparedMedia: Identifiable, Sendable {
    enum Kind: Sendable { case image, video, file }

    let id = UUID()
    var kind: Kind
    /// The file to upload; its last path component is the name others see.
    var fileURL: URL
    var mimeType: String
    var size: Int
    var width: Int?
    var height: Int?
    var duration: TimeInterval?
    var isAnimated = false
    var thumbnail: Thumbnail?
    var blurhash: String?

    var fileName: String { fileURL.lastPathComponent }

    struct Thumbnail: Sendable {
        var fileURL: URL
        var mimeType = "image/jpeg"
        var width: Int
        var height: Int
        var size: Int
    }
}

enum MediaPreparerError: Error {
    case unreadableImage
    case videoExportFailed
}

enum MediaPreparer {
    static let maxSide = 2560
    static let maxGIFBytes = 8 * 1024 * 1024
    static let thumbnailSide = 800
    static let jpegQuality = 0.85

    /// Prepares anything the picker returns.
    static func prepare(_ picked: PickedAttachment, date: Date = .now) async throws -> PreparedMedia {
        switch picked {
        case .photo(let data, let type):
            return try await Task.detached(priority: .userInitiated) { try prepareImage(data: data, type: type, date: date) }.value
        case .video(let url):
            return try await prepareVideo(url)
        case .file(let url):
            return prepareFile(url)
        }
    }

    // MARK: Pictures

    /// A picture's bytes made ready: resized, upright, without metadata (see the file header).
    static func prepareImage(data: Data, type: UTType, date: Date = .now) throws -> PreparedMedia {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] else { throw MediaPreparerError.unreadableImage }
        let folder = AttachmentLoading.temporaryFolder()
        let base = fileBaseName(prefix: "Bild", date: date)
        let thumb = try makeThumbnail(source, folder: folder)
        let blurhash = MediaDecoder.thumbnail(source, index: 0, maxPixels: 32).flatMap { Blurhash.encode($0) }

        // A GIF stays as it is, so it keeps moving.
        if type.conforms(to: .gif), data.count <= maxGIFBytes,
           let width = props[kCGImagePropertyPixelWidth] as? Int, let height = props[kCGImagePropertyPixelHeight] as? Int {
            let url = folder.appendingPathComponent(base + ".gif")
            try data.write(to: url)
            return PreparedMedia(kind: .image, fileURL: url, mimeType: "image/gif", size: data.count, width: width, height: height,
                                 isAnimated: CGImageSourceGetCount(source) > 1, thumbnail: thumb, blurhash: blurhash)
        }

        guard let image = MediaDecoder.thumbnail(source, index: 0, maxPixels: CGFloat(maxSide)) else { throw MediaPreparerError.unreadableImage }
        let png = type.conforms(to: .png)
        let url = folder.appendingPathComponent(base + (png ? ".png" : ".jpg"))
        let out = try encode(image, as: png ? .png : .jpeg)
        try out.write(to: url)
        return PreparedMedia(kind: .image, fileURL: url, mimeType: png ? "image/png" : "image/jpeg", size: out.count,
                             width: image.width, height: image.height, thumbnail: thumb, blurhash: blurhash)
    }

    /// A CGImage written anew as JPEG or PNG. Nothing but the pixels goes in: no EXIF, no GPS.
    static func encode(_ image: CGImage, as type: UTType) throws -> Data {
        let out = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil) else {
            throw MediaPreparerError.unreadableImage
        }
        let options: [CFString: Any] = type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: jpegQuality] : [:]
        CGImageDestinationAddImage(destination, image, options as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw MediaPreparerError.unreadableImage }
        return out as Data
    }

    private static func makeThumbnail(_ source: CGImageSource, folder: URL) throws -> PreparedMedia.Thumbnail? {
        guard let image = MediaDecoder.thumbnail(source, index: 0, maxPixels: CGFloat(thumbnailSide)) else { return nil }
        return try writeThumbnail(image, folder: folder)
    }

    private static func writeThumbnail(_ image: CGImage, folder: URL) throws -> PreparedMedia.Thumbnail {
        let data = try encode(image, as: .jpeg)
        let url = folder.appendingPathComponent("thumbnail.jpg")
        try data.write(to: url)
        return .init(fileURL: url, width: image.width, height: image.height, size: data.count)
    }

    /// "Bild_2026-12-04_15-30-12": the name others see for a picture or video without one.
    static func fileBaseName(prefix: String, date: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd_HH-mm-ss"
        return "\(prefix)_\(format.string(from: date))"
    }

    // MARK: Videos

    /// A video exported to MP4 at 1080p at most, without metadata, with a thumbnail of its
    /// first frame. An export that fails sends the original file as it is.
    static func prepareVideo(_ url: URL, date: Date = .now) async throws -> PreparedMedia {
        let asset = AVURLAsset(url: url)
        let folder = AttachmentLoading.temporaryFolder()
        let target = folder.appendingPathComponent(fileBaseName(prefix: "Video", date: date) + ".mp4")
        let duration = try? await asset.load(.duration).seconds

        var output = url
        var mimeType = UTType(filenameExtension: url.pathExtension)?.preferredMIMEType ?? "video/mp4"
        if let export = AVAssetExportSession(asset: asset, presetName: AVAssetExportPreset1920x1080) {
            export.metadata = []
            export.metadataItemFilter = .forSharing()
            export.shouldOptimizeForNetworkUse = true
            do {
                try await export.export(to: target, as: .mp4)
                output = target
                mimeType = "video/mp4"
            } catch {
                // Keep the original.
            }
        }

        var width: Int?
        var height: Int?
        if let track = try? await AVURLAsset(url: output).loadTracks(withMediaType: .video).first,
           let natural = try? await track.load(.naturalSize), let transform = try? await track.load(.preferredTransform) {
            let size = natural.applying(transform)
            width = Int(abs(size.width).rounded())
            height = Int(abs(size.height).rounded())
        }

        var thumb: PreparedMedia.Thumbnail?
        var blurhash: String?
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: output))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: thumbnailSide, height: thumbnailSide)
        if let frame = try? await generator.image(at: .zero).image {
            thumb = try? writeThumbnail(frame, folder: folder)
            blurhash = Blurhash.encode(frame)
        }
        let size = (try? output.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return PreparedMedia(kind: .video, fileURL: output, mimeType: mimeType, size: size, width: width, height: height,
                             duration: duration, thumbnail: thumb, blurhash: blurhash)
    }

    // MARK: Files

    static func prepareFile(_ url: URL) -> PreparedMedia {
        let type = UTType(filenameExtension: url.pathExtension)
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return PreparedMedia(kind: .file, fileURL: url, mimeType: type?.preferredMIMEType ?? "application/octet-stream", size: size)
    }
}

/// The blurhash of a picture (blurha.sh), 4×3 components, from a small copy of it.
enum Blurhash {
    static func encode(_ image: CGImage, componentsX: Int = 4, componentsY: Int = 3) -> String? {
        // Draw into a small sRGB buffer; 32 px is plenty for 4×3 components.
        let width = min(image.width, 32), height = min(image.height, 32)
        guard width > 0, height > 0 else { return nil }
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .medium
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        return encode(pixels: pixels, width: width, height: height, componentsX: componentsX, componentsY: componentsY)
    }

    /// RGBA bytes, row by row from the top, to a blurhash string.
    static func encode(pixels: [UInt8], width: Int, height: Int, componentsX: Int, componentsY: Int) -> String {
        var factors: [(Double, Double, Double)] = []
        for j in 0..<componentsY {
            for i in 0..<componentsX {
                let normalisation: Double = (i == 0 && j == 0) ? 1 : 2
                var r = 0.0, g = 0.0, b = 0.0
                for y in 0..<height {
                    let cosY = cos(Double.pi * Double(j) * Double(y) / Double(height))
                    for x in 0..<width {
                        let basis = normalisation * cos(Double.pi * Double(i) * Double(x) / Double(width)) * cosY
                        let offset = (y * width + x) * 4
                        r += basis * sRGBToLinear(pixels[offset])
                        g += basis * sRGBToLinear(pixels[offset + 1])
                        b += basis * sRGBToLinear(pixels[offset + 2])
                    }
                }
                let scale = 1 / Double(width * height)
                factors.append((r * scale, g * scale, b * scale))
            }
        }

        var hash = base83(componentsX - 1 + (componentsY - 1) * 9, length: 1)
        let ac = factors.dropFirst()
        var maximum = 1.0
        if let largest = ac.map({ max(abs($0.0), abs($0.1), abs($0.2)) }).max() {
            let quantised = max(0, min(82, Int(floor(largest * 166 - 0.5))))
            maximum = Double(quantised + 1) / 166
            hash += base83(quantised, length: 1)
        } else {
            hash += base83(0, length: 1)
        }
        let dc = factors[0]
        hash += base83((linearToSRGB(dc.0) << 16) + (linearToSRGB(dc.1) << 8) + linearToSRGB(dc.2), length: 4)
        for factor in ac {
            func quant(_ value: Double) -> Int {
                max(0, min(18, Int(floor(signPow(value / maximum, 0.5) * 9 + 9.5))))
            }
            hash += base83(quant(factor.0) * 19 * 19 + quant(factor.1) * 19 + quant(factor.2), length: 2)
        }
        return hash
    }

    private static let characters = Array("0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz#$%*+,-.:;=?@[]^_{|}~")

    static func base83(_ value: Int, length: Int) -> String {
        var result = ""
        for i in 1...length {
            let digit = (value / Int(pow(83, Double(length - i)))) % 83
            result.append(characters[digit])
        }
        return result
    }

    private static func sRGBToLinear(_ value: UInt8) -> Double {
        let v = Double(value) / 255
        return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
    }

    private static func linearToSRGB(_ value: Double) -> Int {
        let v = max(0, min(1, value))
        return v <= 0.0031308 ? Int(v * 12.92 * 255 + 0.5) : Int((1.055 * pow(v, 1 / 2.4) - 0.055) * 255 + 0.5)
    }

    private static func signPow(_ value: Double, _ exp: Double) -> Double {
        copysign(pow(abs(value), exp), value)
    }
}

#endif
