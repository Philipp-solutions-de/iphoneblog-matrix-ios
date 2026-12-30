import XCTest

/// What stands on the screen, for a test that did not find what it looked for.
enum ScreenReport {
    /// The labels, for the failure's message, which is all a CI log keeps; the screen and the element
    /// tree go into the result bundle. All from one snapshot: asked one by one, an element that has
    /// gone meanwhile fails the test with an error of its own.
    static func make(_ app: XCUIApplication, _ name: String) -> String {
        let root = try? app.snapshot()
        var labels: [XCUIElement.ElementType: [String]] = [:], tree = ""
        func walk(_ node: XCUIElementSnapshot, _ depth: Int) {
            labels[node.elementType, default: []].append(node.label)
            tree += String(repeating: " ", count: depth) + "\(node.elementType.rawValue) \(node.frame) '\(node.identifier)' '\(node.label.prefix(80))'\n"
            node.children.forEach { walk($0, depth + 1) }
        }
        if let root { walk(root, 0) }
        XCTContext.runActivity(named: name) { activity in
            let shot = XCTAttachment(screenshot: XCUIScreen.main.screenshot()), text = XCTAttachment(string: tree)
            shot.name = name
            text.name = name + "-tree"
            for attachment in [shot, text] {
                attachment.lifetime = .keepAlways
                activity.add(attachment)
            }
        }
        guard root != nil else { return "the screen gave no element tree" }
        func some(_ type: XCUIElement.ElementType) -> [String] { (labels[type] ?? []).filter { !$0.isEmpty }.prefix(15).map { String($0.prefix(60)) } }
        return "texts: \(some(.staticText)), buttons: \(some(.button)), images: \(some(.image)), spinners: \(labels[.activityIndicator]?.count ?? 0)"
    }
}
