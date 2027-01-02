import UIKit

/// How wide a text is in one line. Each text is measured once per font and then kept: every pill of
/// the #one room bar needs the widths of all names, at every redraw.
@MainActor
final class TextWidths {
    static let shared = TextWidths()

    private struct Key: Hashable { let text: String, font: UIFont }
    private var kept: [Key: CGFloat] = [:]
    /// How often a text was measured, for the tests.
    private(set) var measurements = 0

    func width(of text: String, _ font: UIFont) -> CGFloat {
        let key = Key(text: text, font: font)
        if let width = kept[key] { return width }
        measurements += 1
        let width = ceil((text as NSString).size(withAttributes: [.font: font]).width)
        kept[key] = width
        return width
    }
}
