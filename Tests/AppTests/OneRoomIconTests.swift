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
        XCTAssertEqual(OneRoomIcon.symbol(forRoom: "Software"), "cube")
    }

    /// The web chat's set (chat-web#122): a cube (Thorsten, 2026-12-10), an outlined smiley, a floppy disk.
    func testTheRoomsMatchTheWebChat() {
        XCTAssertEqual(OneRoomIcon.symbol(forRoom: "software"), "cube")
        XCTAssertEqual(OneRoomIcon.symbol(forRoom: "entertainment"), "room.entertainment")
        XCTAssertEqual(OneRoomIcon.symbol(forRoom: "releases"), "room.releases")
    }

    func testOurOwnSymbolsAreSymbols() {
        // Symbolsets, not pictures: they take the pills' font weight like the system's.
        for name in OneRoomIcon.custom {
            XCTAssertNotNil(UIImage(named: name)?.symbolConfiguration, "\(name) is no symbol image")
        }
    }

    func testAnUnnamedRoomGetsTheNumberSign() {
        XCTAssertEqual(OneRoomIcon.symbol(forRoom: "Fotos"), "number")
    }

    func testTheRoomBarShowsSoftware() {
        XCTAssertTrue(OneRoomBar.shows(.init(id: "!s:x", name: "software", topic: nil, locked: false)))
    }
}
