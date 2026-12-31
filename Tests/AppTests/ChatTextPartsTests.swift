@testable import IBChatKit
import XCTest

/// What a message's menu finds to copy on its own (hub#260). All addresses and numbers are invented.
@MainActor
final class ChatTextPartsTests: XCTestCase {
    private func address(_ text: String) -> String? { ChatTextParts.find(in: text).address }
    private func number(_ text: String) -> String? { ChatTextParts.find(in: text).phoneNumber }

    func testAddressesAsTheyAreWritten() {
        XCTAssertEqual(address("Hier die Adresse: Petra Beispiel, Musterstraße 12, 12345 Musterstadt"), "Musterstraße 12, 12345 Musterstadt")
        XCTAssertEqual(address("Petra Beispiel\nMusterstraße 12\n12345 Musterstadt"), "Musterstraße 12\n12345 Musterstadt")
        XCTAssertEqual(address("Musterweg 7a, 50667 Köln"), "Musterweg 7a, 50667 Köln")
        XCTAssertEqual(address("Beispielgasse 5/12, 1010 Wien"), "Beispielgasse 5/12, 1010 Wien")
        XCTAssertEqual(address("Bahnhofstrasse 1, 8001 Zürich"), "Bahnhofstrasse 1, 8001 Zürich")
    }

    func testTheFirstOfTwo() {
        XCTAssertEqual(address("Musterweg 7a, 50667 Köln oder Musterstraße 12, 12345 Musterstadt"), "Musterweg 7a, 50667 Köln")
        XCTAssertEqual(number("030 12345678 oder +49 151 23456789"), "030 12345678")
    }

    func testNothingInAnOrdinaryMessage() {
        for text in ["", "Hallo zusammen", "Das iPhone 17 Pro kostet 1299 Euro, iOS 26.2 kam am 12.12.", "Treffen wir uns morgen um 18 Uhr?",
                     "Ich habe heute das Update auf 26.3 gemacht", "Am 01.02.2027 um 19:30 Uhr", "Der Akku hält 10-12 Stunden"] {
            XCTAssertEqual(ChatTextParts.find(in: text), ChatTextParts(), text)
        }
    }

    func testPhoneNumbers() {
        for (text, expected) in [("Ruf mich an: 030 12345678", "030 12345678"), ("Meine Nummer: +49 151 23456789", "+49 151 23456789"),
                                 ("0151 23456789", "0151 23456789"), ("Handy 015123456789", "015123456789"), ("Tel.: 030/12345678", "030/12345678"),
                                 ("Telefonnummer 03012345678", "03012345678"), ("Tel.-Nr. 030 12345678", "030 12345678"),
                                 ("Bestellnummer 0815-4711, Telefon 030 12345678", "030 12345678")] {
            XCTAssertEqual(number(text), expected, text)
        }
    }

    /// The system's own detector takes some of these for phone numbers. In doubt the menu offers nothing.
    func testAnotherNumberIsNoPhoneNumber() {
        for text in ["Bestellnummer 4711-0815", "Bestellnummer: 030 12345678", "Meine Bestellnr. 0151 23456789", "Bestellung 0301 2345678",
                     "Sendungsnummer 00340434161094042557", "Sendungsnummer:\n0034 0434 1610", "Die Sendung 0151 23456789 ist da",
                     "Auftrag 030/12345678", "Rechnung Nr. 030 12345678", "Kundennummer 0171 2345678", "Tracking-ID 0123 4567890",
                     "Seriennummer 0123 456789", "Postnummer 12345678", "0815-4711", "0123456789", "4711-0815", "12345678", "030-1234567-1234567",
                     "IBAN DE00 1234 5678 9012 3456 78", "https://example.org/030/12345678", "PIN 0123 45678",
                     "Bei der Telekom 0123456789", "Handyvertrag 0301 2345678"] {
            XCTAssertNil(number(text), text)
        }
    }
}
