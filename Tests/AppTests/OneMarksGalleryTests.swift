import SwiftUI
import XCTest
@testable import iphoneblog

/// ios#460: renders the #one hub's tiles in today's look and the designs A, B and C, light and
/// dark and at a large text size, as PNGs for the design page. Writes to ONE_MARKS_OUT when set
/// (UNIT_ONLY=OneMarksGalleryTests), else to the temporary folder; checks only that each renders.
@MainActor
final class OneMarksGalleryTests: XCTestCase {
    func testRenderAllDesigns() throws {
        let folder = URL(fileURLWithPath: ProcessInfo.processInfo.environment["ONE_MARKS_OUT"] ?? NSTemporaryDirectory())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let sizes: [(String, DynamicTypeSize)] = [("", .large), ("-ax3", .accessibility3)]
        for marks in OneRooms.Marks.allCases {
            for scheme in [ColorScheme.light, .dark] {
                for (suffix, size) in sizes {
                    let name = "\(marks.rawValue)-\(scheme == .dark ? "dark" : "light")\(suffix).png"
                    try render(OneMarksGallery(marks: marks), scheme, size, to: folder.appendingPathComponent(name))
                    try render(FoyerMarksGallery(marks: marks), scheme, size, to: folder.appendingPathComponent("ipad-" + name))
                }
            }
        }
    }

    private func render(_ view: some View, _ scheme: ColorScheme, _ size: DynamicTypeSize, to url: URL) throws {
        let renderer = ImageRenderer(content: view.environment(\.colorScheme, scheme).environment(\.dynamicTypeSize, size))
        renderer.scale = 3
        let image = try XCTUnwrap(renderer.uiImage, url.lastPathComponent)
        try XCTUnwrap(image.pngData()).write(to: url)
    }
}
