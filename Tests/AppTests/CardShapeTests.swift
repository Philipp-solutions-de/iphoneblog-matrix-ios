import SwiftUI
import XCTest
@testable import iphoneblog

/// The cards' and tiles' shape (Theme.swift, CardShape): the iOS Settings app's grouped section,
/// continuous corners at the system's radius (#315).
final class CardShapeTests: XCTestCase {
    func testTheCardShapeHasContinuousCorners() {
        XCTAssertEqual(CardShape.shape.style, .continuous)
    }

    func testTheRadiusIsTheSettingsApps() {
        if #available(iOS 26, *) {
            XCTAssertEqual(CardShape.radius, 26)
        } else {
            XCTAssertEqual(CardShape.radius, 10)
        }
        XCTAssertEqual(CardShape.shape.cornerSize, CGSize(width: CardShape.radius, height: CardShape.radius))
    }
}
