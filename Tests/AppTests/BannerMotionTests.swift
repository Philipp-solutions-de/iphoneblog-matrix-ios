@testable import IBChatKit
@testable import iphoneblog
import SwiftUI
import UIKit
import XCTest

/// The connection banner comes and goes above the input field (ios#610), looked at frame by frame: no part
/// of it ever lies over the field and its send button, and these stay where they are.
@MainActor
final class BannerMotionTests: XCTestCase {
    /// The banner as it was: it slides up from below.
    private struct Sliding: View {
        @ObservedObject private var status = ConnectionStatus.shared
        var body: some View {
            Group {
                if status.state != .good { Color.orange.frame(height: 76).transition(.move(edge: .bottom)) }
            }
            .animation(.default, value: status.state)
        }
    }

    /// A white page; the field is empty, so whatever lies there shows, with a blue line as its lower edge.
    private struct Page: View {
        let moved: (CGRect) -> Void
        var body: some View {
            Color.white.ignoresSafeArea()
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    VStack(spacing: 0) {
                        Color.clear.frame(height: 60)
                        Color.blue.frame(height: 12)
                    }
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { moved($0) }
                    .modifier(ChatComposerNoticePlace())
                }
        }
    }

    /// One look at the screen: how many points in each part are not as they are without a banner.
    private struct Look { var field = 0, edge = 0, above = 0 }

    private var window: UIWindow!
    private var oldNotice: (() -> AnyView)!
    private var fields: [CGRect] = []
    private var looks: [Look] = []
    private var link: CADisplayLink?

    override func setUp() async throws {
        try await super.setUp()
        oldNotice = ChatComposerNotice.shared.view
        connection("switch") // good, whatever becomes of the requests the app itself makes
        XCTAssertEqual(ConnectionStatus.shared.state, .good)
    }

    override func tearDown() async throws {
        link?.invalidate()
        connection(nil)
        ChatComposerNotice.shared.view = oldNotice
        window?.isHidden = true
        window = nil
        try await super.tearDown()
    }

    func testTheBannerNeverLiesOverTheField() async throws {
        try await film { AnyView(ConnectionBanner(aboveInput: true) { }) }
        XCTAssertEqual(looks.filter { $0.field > 0 }.count, 0, "of \(looks.count) frames the banner lay over the field in these: \(looks.map(\.field))")
        XCTAssertEqual(looks.filter { $0.edge > 0 }.count, 0, "the field moved on screen: \(looks.map(\.edge))")
        // The layout's sums differ in the last digit (768.0000000000001); a pixel is a third of a point.
        let tops = fields.map(\.minY)
        XCTAssertLessThan(try XCTUnwrap(tops.max()) - XCTUnwrap(tops.min()), 0.01, "the field moved: \(fields)")
    }

    /// The test's own check: a banner that slides is seen over the field.
    func testASlidingBannerIsSeenOverTheField() async throws {
        try await film { AnyView(Sliding()) }
        XCTAssertGreaterThan(looks.filter { $0.field > 0 }.count, 0, "none of \(looks.count) frames shows it")
    }

    /// The banner comes and goes five times.
    private func film(_ banner: @escaping () -> AnyView) async throws {
        ChatComposerNotice.shared.view = banner
        window = UIWindow(windowScene: try XCTUnwrap(UIApplication.shared.connectedScenes.first as? UIWindowScene))
        window.overrideUserInterfaceStyle = .light
        window.rootViewController = UIHostingController(rootView: Page { [weak self] in self?.fields.append($0) })
        window.isHidden = false
        try await Task.sleep(for: .seconds(1))
        fields = [try XCTUnwrap(fields.last, "no field")]
        let still = look()
        XCTAssertEqual([still.field, still.edge, still.above], [0, 0, 0], "the page is not empty without a banner, so this shows nothing")
        link = CADisplayLink(target: self, selector: #selector(frame))
        link?.add(to: .main, forMode: .common)
        for _ in 0..<5 {
            for isWeak in [true, false] {
                connection(isWeak ? "weak" : "switch")
                try await Task.sleep(for: .seconds(0.8))
                XCTAssertEqual(look().above > 0, isWeak, "the banner is not \(isWeak ? "there" : "gone")")
            }
        }
        link?.invalidate()
        XCTAssertGreaterThan(looks.count, 80, "too few frames to say anything")
    }

    /// The app's own switch for tests (ConnectionStatus.state), set while it runs.
    private func connection(_ value: String?) {
        ConnectionStatus.shared.objectWillChange.send()
        if let value { setenv("IPHONEBLOG_CONNECTION", value, 1) } else { unsetenv("IPHONEBLOG_CONNECTION") }
    }

    @objc private func frame() { looks.append(look()) }

    /// What is on screen now, animations in between included.
    private func look() -> Look {
        guard let field = fields.first else { return Look() }
        let area = CGRect(x: 0, y: field.minY - 70, width: window.bounds.width, height: field.height + 70).integral
        let width = Int(area.width), height = Int(area.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: area.size, format: format).image { _ in
            window.drawHierarchy(in: window.bounds.offsetBy(dx: 0, dy: -area.minY), afterScreenUpdates: false)
        }
        let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
        guard let context, let image = image.cgImage, let data = context.data else { return Look() }
        context.draw(image, in: CGRect(origin: .zero, size: area.size))
        let pixels = data.assumingMemoryBound(to: UInt8.self)
        var look = Look()
        for y in 0..<height {
            for x in stride(from: 0, to: width, by: 2) {
                let at = (y * width + x) * 4, red = pixels[at], blue = pixels[at + 2]
                switch y {
                case ..<68: if red < 200 || blue < 200 { look.above += 1 }
                case 72..<128: if red < 235 || blue < 235 { look.field += 1 }
                case 133..<139: if red > 60 || blue < 200 { look.edge += 1 }
                default: break
                }
            }
        }
        return look
    }
}
