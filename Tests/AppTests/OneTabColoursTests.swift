import SwiftUI
import UIKit
import XCTest
@testable import iphoneblog

/// The #one tab's colours (#306, #302): its highlight, counts and tab badge in the #one red
/// (#DA505A light, #EB686E dark since ios#464); the other tabs' badges stay teal.
final class OneTabColoursTests: XCTestCase {
    private func hex(_ colour: UIColor, dark: Bool) -> UInt32 {
        let resolved = colour.resolvedColor(with: UITraitCollection(userInterfaceStyle: dark ? .dark : .light))
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        resolved.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
    }

    func testTheOneTabIsRed() {
        for dark in [false, true] {
            let red: UInt32 = dark ? 0xEB686E : 0xDA505A, teal: UInt32 = dark ? 0x1B9791 : 0x149791
            XCTAssertEqual(hex(UIColor(Theme.oneAccent), dark: dark), red, "accent, dark \(dark)")
            XCTAssertEqual(hex(TabBadgeTint.TintView.colour(forTab: "one"), dark: dark), red, "#one badge, dark \(dark)")
            XCTAssertEqual(hex(TabBadgeTint.TintView.colour(forTab: "Für dich"), dark: dark), teal, "Für dich stays teal")
        }
        XCTAssertEqual(hex(UIColor(Theme.oneHighlight), dark: false), 0xFDECED)
        XCTAssertEqual(hex(UIColor(Theme.oneHighlight), dark: true), 0x2E1819)
    }
}
