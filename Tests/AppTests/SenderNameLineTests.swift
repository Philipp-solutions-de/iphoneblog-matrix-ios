@testable import IBChatKit
import SwiftUI
import UIKit
import XCTest

/// A row's writer shows as one name line while the name resolves (ios#456). Element X animates
/// a whole row when its delivery status changes (TimelineStyler), and an own reply's name turns
/// from the fallback into the display name in that same update: the name must not cross-fade,
/// which drew the old and the new name on top of each other.
@MainActor
final class SenderNameLineTests: XCTestCase {
    private final class Row: ObservableObject {
        @Published var name: String
        @Published var sent = false
        init(name: String) { self.name = name }
    }

    /// The header as the row styler builds it, under the animation TimelineStyler puts on a row.
    private struct Header: View {
        @ObservedObject var row: Row
        var body: some View {
            ChatSenderName(row.name)
                .font(.system(size: 28, weight: .bold))
                .foregroundStyle(.black)
                .lineLimit(1)
                .frame(width: 320, height: 60, alignment: .leading)
                .background(.white)
                .animation(.linear(duration: 3), value: row.sent)
        }
    }

    func testTheNameIsOneLineWhileItResolves() async throws {
        // Sending → sent, and the fallback becomes the display name, in one update.
        let row = Row(name: "@neu")
        let moving = try await show(Header(row: row))
        row.name = "Neue Testerin"
        row.sent = true
        try await Task.sleep(for: .milliseconds(600))
        let during = snapshot(moving.view)

        let settled = try await show(Header(row: Row(name: "Neue Testerin")), at: 100)
        let after = snapshot(settled.view)
        let differing = Self.differingPixels(during, after)
        XCTAssertLessThan(differing, 20, "mid-update the row shows more than the new name (\(differing) pixels differ): the old and new name cross-fade")
    }

    private var windows: [UIWindow] = []

    override func tearDown() {
        windows.forEach { $0.isHidden = true }
        windows = []
        super.tearDown()
    }

    private func show(_ view: some View, at y: CGFloat = 0) async throws -> UIViewController {
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        window.frame = CGRect(x: 0, y: 200 + y, width: 320, height: 60)
        window.windowLevel = .alert + 1
        let host = UIHostingController(rootView: view)
        window.rootViewController = host
        window.isHidden = false
        windows.append(window)
        try await Task.sleep(for: .milliseconds(400))
        return host
    }

    /// What the screen shows of the view right now, mid-animation included.
    private func snapshot(_ view: UIView) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(bounds: view.bounds, format: format).image { _ in
            _ = view.drawHierarchy(in: view.bounds, afterScreenUpdates: false)
        }
    }

    private static func differingPixels(_ a: UIImage, _ b: UIImage) -> Int {
        func rgba(_ image: UIImage) -> [UInt8] {
            guard let cg = image.cgImage else { return [] }
            var data = [UInt8](repeating: 0, count: cg.width * cg.height * 4)
            let context = CGContext(data: &data, width: cg.width, height: cg.height, bitsPerComponent: 8,
                                    bytesPerRow: cg.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            context?.draw(cg, in: CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
            return data
        }
        let x = rgba(a), y = rgba(b)
        guard !x.isEmpty, x.count == y.count else { return Int.max }
        var count = 0
        for i in stride(from: 0, to: x.count, by: 4) where abs(Int(x[i]) - Int(y[i])) > 24 { count += 1 }
        return count
    }
}
