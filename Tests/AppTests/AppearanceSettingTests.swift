import XCTest
import UIKit
@testable import iphoneblog

/// Darstellung on Ich (AppearanceSetting.swift): the stored choice and the trait it sets.
final class AppearanceSettingTests: XCTestCase {
    private var defaults: UserDefaults!
    private let suite = "AppearanceSettingTests"

    override func setUp() {
        defaults = UserDefaults(suiteName: suite)
        defaults.removePersistentDomain(forName: suite)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suite)
    }

    func testAutomatischIsTheDefault() {
        XCTAssertEqual(AppAppearance.stored(in: defaults), .system)
        XCTAssertEqual(AppAppearance.system.style, .unspecified)
    }

    func testTheChoiceIsKept() {
        for choice in AppAppearance.allCases {
            defaults.set(choice.rawValue, forKey: AppAppearance.key)
            XCTAssertEqual(AppAppearance.stored(in: defaults), choice)
        }
        XCTAssertEqual(AppAppearance.light.style, .light)
        XCTAssertEqual(AppAppearance.dark.style, .dark)
    }

    func testAnUnknownValueReadsAutomatisch() {
        defaults.set("sepia", forKey: AppAppearance.key)
        XCTAssertEqual(AppAppearance.stored(in: defaults), .system)
    }

    func testGermanLabelsInMenuOrder() {
        XCTAssertEqual(AppAppearance.allCases.map(\.label), ["Hell", "Dunkel", "Automatisch"])
    }
}
