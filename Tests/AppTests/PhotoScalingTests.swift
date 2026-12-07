import CoreGraphics
import IBChatKit
import ImageIO
import UniformTypeIdentifiers
import XCTest

/// The photo size rule (#172): what members share is at most 1600 px on the long side, JPEG 0.7.
final class PhotoScalingTests: XCTestCase {
    func testPhoneCameraPhotoComesOut1600By1200AndUnder500KB() throws {
        let photo = try Self.cameraPhoto(width: 4032, height: 3024)
        let shrunk = try XCTUnwrap(PhotoScaling.shrink(photo, png: false))

        XCTAssertEqual(shrunk.width, 1600)
        XCTAssertEqual(shrunk.height, 1200)
        XCTAssertLessThan(shrunk.data.count, 500_000, "\(shrunk.data.count) bytes")

        let source = try XCTUnwrap(CGImageSourceCreateWithData(shrunk.data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let props = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        XCTAssertEqual(props[kCGImagePropertyPixelWidth] as? Int, 1600)
        XCTAssertNil(props[kCGImagePropertyGPSDictionary], "the camera's location went along")
    }

    func testSmallPictureIsNotEnlargedAndPNGStaysPNG() throws {
        let screenshot = try Self.cameraPhoto(width: 800, height: 600, type: .png)
        let shrunk = try XCTUnwrap(PhotoScaling.shrink(screenshot, png: true))

        XCTAssertEqual(shrunk.width, 800)
        XCTAssertEqual(shrunk.height, 600)
        let source = try XCTUnwrap(CGImageSourceCreateWithData(shrunk.data as CFData, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
    }

    /// A photo-like picture (gradient sky, many soft shapes) with a GPS location, as a camera writes it.
    private static func cameraPhoto(width: Int, height: Int, type: UTType = .jpeg) throws -> Data {
        let space = CGColorSpaceCreateDeviceRGB()
        let context = try XCTUnwrap(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        let gradient = try XCTUnwrap(CGGradient(colorSpace: space,
                                                colorComponents: [0.2, 0.4, 0.8, 1, 0.9, 0.8, 0.6, 1], locations: [0, 1], count: 2))
        context.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: height), options: [])
        var seed: UInt64 = 172
        func next() -> CGFloat {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return CGFloat(seed >> 33) / CGFloat(UInt32.max >> 1)
        }
        for _ in 0..<400 {
            context.setFillColor(red: next(), green: next(), blue: next(), alpha: 0.5)
            let side = CGFloat(width) * (0.02 + 0.1 * next())
            context.fillEllipse(in: CGRect(x: next() * CGFloat(width), y: next() * CGFloat(height), width: side, height: side * 0.7))
        }
        let image = try XCTUnwrap(context.makeImage())
        let out = NSMutableData()
        let destination = try XCTUnwrap(CGImageDestinationCreateWithData(out, type.identifier as CFString, 1, nil))
        let gps: [CFString: Any] = [kCGImagePropertyGPSLatitude: 52.52, kCGImagePropertyGPSLatitudeRef: "N",
                                    kCGImagePropertyGPSLongitude: 13.40, kCGImagePropertyGPSLongitudeRef: "E"]
        CGImageDestinationAddImage(destination, image, [kCGImagePropertyGPSDictionary: gps,
                                                        kCGImageDestinationLossyCompressionQuality: 0.95] as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return out as Data
    }
}
