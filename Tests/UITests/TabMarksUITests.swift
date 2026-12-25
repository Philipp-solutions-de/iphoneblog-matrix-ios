import XCTest

/// The marks in the iPad's bar (ios#551, C2, C10): with them every tab still has its place, "Threads"
/// is marked in the #one red and "Für dich" in teal, whichever tab is open. The colours come from
/// the screen: no element tells them.
final class TabMarksUITests: XCTestCase {
    private static let tabs = ["Mediathek", "Blog", "Foyer", "Threads", "Für dich", "Suchen"]
    private enum Colour: String { case red, teal, none, other }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    func testTheMarksFitInTheBarAndKeepTheirColours() throws {
        try XCTSkipUnless(RedDotsRig.isPad, "the iPhone has \"Threads\" on the hub")
        XCUIDevice.shared.orientation = .portrait
        let rig = try RedDotsRig(self, room: "Leiste")
        // A reply that notifies would count in "Für dich", too.
        try rig.member.mentionsOnly(in: rig.room)
        let root = try rig.anna.send("Fadenstart \(rig.stamp)", in: rig.room)
        try rig.member.readReceipt(root, in: rig.room, thread: "main")
        _ = try rig.anna.send("Antwort \(rig.stamp)", in: rig.room, thread: root)
        let app = rig.launch()
        var faults: [String] = []
        func check(_ state: String, threads: Colour, forYou: Colour) {
            // The bar draws a badge late and animates it in; it is painted over three seconds.
            var found: [String] = []
            _ = waitUntil(timeout: 15) { found = self.faults(app, threads: threads, forYou: forYou); return found.isEmpty }
            faults += found.map { "\(state): \($0)" }
            attach(app, "tab-marks-\(state)")
        }

        XCTAssertTrue(waitUntil(timeout: 120) { RedDotsRig.isMarked(rig.threadsEntry(app)) }, "\"Threads\" has no mark")
        check("only Threads", threads: .red, forYou: .none)
        for tab in ["Mediathek", "Blog", "Foyer"] {
            open(tab, app)
            check("only Threads, on \(tab)", threads: .red, forYou: .none)
        }

        let mention = try rig.anna.send("Raum \(rig.stamp)", in: rig.room, mention: rig.member.userID)
        check("both", threads: .red, forYou: .teal)
        for tab in ["Mediathek", "Für dich", "Blog"] {
            open(tab, app)
            check("both, on \(tab)", threads: .red, forYou: .teal)
        }

        var last = ""
        for n in 1...100 { last = try rig.anna.send("Erwähnung \(n)", in: rig.room, mention: rig.member.userID, thread: root) }
        XCTAssertTrue(waitUntil(timeout: 60) { rig.threadsEntry(app).label.contains("100") || rig.threadsEntry(app).label.contains("99") },
                      "not all mentions: \(rig.threadsEntry(app).label)")
        check("99+", threads: .red, forYou: .teal)

        try rig.member.readReceipt(last, in: rig.room, thread: root)
        XCTAssertTrue(waitUntil(timeout: 60) { RedDotsRig.isClear(rig.threadsEntry(app)) }, "\"Threads\" keeps its mark")
        check("only Für dich", threads: .none, forYou: .teal)
        XCTAssertTrue(rig.isNew(mention), "the room's mention is read, and Für dich had nothing to show")
        XCTAssertEqual(faults, [])
    }

    /// The bar's buttons, from one look at the screen: a tab that found no room is not among them.
    private func bar(_ app: XCUIApplication) -> [String: CGRect] {
        guard let screen = try? app.snapshot() else { return [:] }
        var found: [String: CGRect] = [:]
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .button, node.frame.width > 0, node.frame.minY < 100,
               let tab = Self.tabs.first(where: { node.label.hasPrefix($0) }), found[tab] == nil { found[tab] = node.frame }
            node.children.forEach(walk)
        }
        walk(screen)
        return found
    }

    private func open(_ tab: String, _ app: XCUIApplication) {
        guard let frame = bar(app)[tab] else { return XCTFail("\(tab) is not in the bar") }
        app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
    }

    private func faults(_ app: XCUIApplication, threads: Colour, forYou: Colour) -> [String] {
        let bar = bar(app), missing = Self.tabs.filter { bar[$0] == nil }
        var found = missing.isEmpty ? [] : ["not in the bar: \(missing.joined(separator: ", "))"]
        // The screen, not the app: the app's own picture came out cropped now and then.
        let shot = XCUIScreen.main.screenshot().image
        for (name, colour) in [("Threads", threads), ("Für dich", forYou)] {
            guard let tab = bar[name] else { continue }
            let (seen, pixels) = badge(at: tab, in: shot)
            if seen != colour { found.append("\(name) is \(seen.rawValue), not \(colour.rawValue) (\(pixels), tab at \(tab))") }
        }
        return found
    }

    /// The badge stands at the tab's upper right corner. Its upper half: beside the lower one is
    /// the title, teal itself in the tab that is open.
    private func badge(at tab: CGRect, in shot: UIImage) -> (Colour, String) {
        guard let whole = shot.cgImage else { return (.none, "no picture") }
        let scale = shot.scale
        let corner = CGRect(x: tab.midX, y: tab.midY - 20, width: tab.width / 2 + 14, height: 10).applying(.init(scaleX: scale, y: scale))
        guard let image = whole.cropping(to: corner) else { return (.none, "outside") }
        let width = image.width, height = image.height
        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        guard let context = CGContext(data: &pixels, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return (.none, "no pixels") }
        context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
        var red = 0, teal = 0, other = 0
        for i in stride(from: 0, to: pixels.count, by: 4) {
            let rgb = (0..<3).map { Double(pixels[i + $0]) }
            guard rgb.max()! - rgb.min()! > 60 else { continue } // white, grey, black
            // #DA505A or #EB686E: iOS's own badge red (#FF3B30) is another one.
            if [[218.0, 80, 90], [235.0, 104, 110]].contains(where: { zip($0, rgb).allSatisfy { abs($0 - $1) < 26 } }) {
                red += 1
            } else if rgb[1] > rgb[0], rgb[2] > rgb[0] { teal += 1 } else { other += 1 }
        }
        let most = max(red, teal, other)
        let counts = "red \(red), teal \(teal), other \(other)"
        guard most > 150 else { return (.none, counts) }
        return (most == red ? .red : most == teal ? .teal : .other, counts)
    }
}
