import SwiftUI
import XCTest
@testable import iphoneblog

/// ios#460: renders the #one hub's tiles and the iPad Foyer in design C3, light and
/// dark and at a large text size, as PNGs for the design page. Writes to ONE_MARKS_OUT when set
/// (UNIT_ONLY=OneMarksGalleryTests); without it checks only that each renders, writing nothing.
@MainActor
final class OneMarksGalleryTests: XCTestCase {
    func testRenderAllDesigns() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ONE_MARKS_OUT"] ?? NSTemporaryDirectory())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sizes: [(String, DynamicTypeSize)] = [("", .large), ("-ax3", .accessibility3)]
        do {
            for scheme in [ColorScheme.light, .dark] {
                for (suffix, size) in sizes {
                    let name = "c3-\(scheme == .dark ? "dark" : "light")\(suffix).png"
                    try render(OneMarksGallery(), scheme, size, to: folder.appendingPathComponent(name))
                    try render(FoyerMarksGallery(), scheme, size, to: folder.appendingPathComponent("ipad-" + name))
                }
            }
        }
    }

    private func render(_ view: some View, _ scheme: ColorScheme, _ size: DynamicTypeSize, to url: URL) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, size))
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage, url.lastPathComponent)
        XCTAssertGreaterThan(image.size.width * image.size.height, 0, "\(url.lastPathComponent) rendered empty")
        // The PNGs are only for the design page. On a CI Mac the encoder failed now and then
        // ("zlib error / No IDATs written", main red-3), so encode only when asked to.
        guard writes else { return }
        try XCTUnwrap(image.pngData(), "no PNG for \(url.lastPathComponent)").write(to: url)
    }

    private var writes: Bool { ProcessInfo.processInfo.environment["ONE_MARKS_OUT"] != nil }
}
