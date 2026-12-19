import SwiftUI
import UIKit
import XCTest
@testable import iphoneblog

/// The four brand colours (ios#464, Thorsten 2026-12-18: "Colors are defined in the iphoneblog
/// design system"): teal #149791 light / #1B9791 dark, red #DA505A light / #EB686E dark for
/// #one. Every teal and red the app draws is one of them, in both modes; any other is a bug.
final class BrandColoursTests: XCTestCase {
    private func hex(_ colour: UIColor, dark: Bool, one: Bool = false) -> UInt32 {
        var traits = UITraitCollection(userInterfaceStyle: dark ? .dark : .light)
        if one { traits = traits.modifyingTraits { $0[OneTintTrait.self] = true } }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        colour.resolvedColor(with: traits).getRed(&r, green: &g, blue: &b, alpha: &a)
        return UInt32((r * 255).rounded()) << 16 | UInt32((g * 255).rounded()) << 8 | UInt32((b * 255).rounded())
    }

    private func teal(_ dark: Bool) -> UInt32 { dark ? 0x1B9791 : 0x149791 }
    private func red(_ dark: Bool) -> UInt32 { dark ? 0xEB686E : 0xDA505A }

    func testTealsAreTheBrandTeal() {
        let teals: [(String, Color)] = [("teal", Theme.teal), ("tealBright", Theme.tealBright), ("button", Theme.button),
                                        ("badge", Theme.badge), ("bot", Theme.bot), ("roomPillOpen", Theme.roomPillOpen),
                                        ("avatar 0", Theme.avatarColors[0])]
        for dark in [false, true] {
            for (name, colour) in teals {
                // Inside the #one tab too: the #one tint is off (Theme, "The #one tint").
                for one in [false, true] {
                    XCTAssertEqual(hex(UIColor(colour), dark: dark, one: one), teal(dark), "\(name), dark \(dark), #one \(one)")
                }
            }
        }
    }

    func testRedsAreTheBrandRed() {
        let reds: [(String, Color)] = [("coral", Theme.coral), ("coralText", Theme.coralText),
                                       ("coralButton", Theme.coralButton), ("oneAccent", Theme.oneAccent)]
        for dark in [false, true] {
            for (name, colour) in reds {
                XCTAssertEqual(hex(UIColor(colour), dark: dark), red(dark), "\(name), dark \(dark)")
            }
        }
    }

    /// The system tint (asset AccentColor, from brand.env) is the brand teal too.
    func testTheAccentColourIsTheBrandTeal() throws {
        let accent = try XCTUnwrap(UIColor(named: "AccentColor", in: Bundle(for: AppModel.self), compatibleWith: nil))
        XCTAssertEqual(hex(accent, dark: false), 0x149791)
        XCTAssertEqual(hex(accent, dark: true), 0x1B9791)
    }

    /// The avatars: the brand teal and greys only, no other teal.
    func testAvatarsHaveNoOtherTeal() {
        for colour in Theme.avatarColors.dropFirst() {
            let value = hex(UIColor(colour), dark: false)
            let (r, g, b) = (Int(value >> 16), Int(value >> 8 & 0xFF), Int(value & 0xFF))
            XCTAssertLessThan(max(r, g, b) - min(r, g, b), 0x20, String(format: "avatar %06X is no grey", value))
        }
    }
}
