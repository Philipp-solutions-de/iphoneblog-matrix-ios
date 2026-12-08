import XCTest
import UIKit
@testable import iphoneblog

/// The #one rooms' icons (OneRoomIcon.swift): every named room has a symbol this iOS can draw,
/// so no pill falls back to the number sign by a typo.
final class OneRoomIconTests: XCTestCase {
    func testEveryNamedRoomHasADrawableSymbol() {
        for room in ["allgemein", "entertainment", "market", "software", "bugs", "releases"] {
            let symbol = OneRoomIcon.symbol(forRoom: room)
            XCTAssertNotEqual(symbol, "number", "\(room) has no icon")
            let image = OneRoomIcon.custom.contains(symbol) ? UIImage(named: symbol) : UIImage(systemName: symbol)
            XCTAssertNotNil(image, "\(room): \(symbol) is no symbol here")
        }
    }

    func testNameCaseDoesNotMatter() {
        XCTAssertEqual(OneRoomIcon.symbol(forRoom: "Software"), "room.software")
    }

    func testOurOwnSymbolIsASymbol() {
        // A symbolset, not a picture: it takes the pills' font weight like the system's.
        let image = UIImage(named: "room.software")
        XCTAssertNotNil(image?.symbolConfiguration, "room.software is no symbol image")
    }

    func testAnUnnamedRoomGetsTheNumberSign() {
        XCTAssertEqual(OneRoomIcon.symbol(forRoom: "Fotos"), "number")
    }

    func testTheRoomBarShowsSoftware() {
        XCTAssertTrue(OneRoomBar.shows(.init(id: "!s:x", name: "software", topic: nil, locked: false)))
    }
}
