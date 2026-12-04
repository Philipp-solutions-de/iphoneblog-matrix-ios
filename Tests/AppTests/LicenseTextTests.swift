import XCTest
@testable import iphoneblog

/// Lizenzen under Ich shows LICENSE and NOTICE from the bundle, unwrapped for a phone.
final class LicenseTextTests: XCTestCase {
    func testBothFilesAreBundled() {
        XCTAssertTrue(LicenseText.bundled("LICENSE").contains("GNU AFFERO GENERAL PUBLIC LICENSE"))
        XCTAssertTrue(LicenseText.bundled("NOTICE").contains("Element X iOS"))
        XCTAssertTrue(LicenseText.bundled("NOTICE").contains("Apache License 2.0"))
    }

    func testWrappedLinesJoinAndParagraphsStay() {
        let text = "This program is free software: you can\n  redistribute it.\n\n  Second\nparagraph.\n"
        XCTAssertEqual(LicenseText.paragraphs(text), ["This program is free software: you can redistribute it.", "Second paragraph."])
    }

    func testAListAfterAColonKeepsItsLines() {
        let text = "It contains (https://example.org):\n  Copyright 2025 A.\n  Licensed under X."
        XCTAssertEqual(LicenseText.paragraphs(text), ["It contains (https://example.org):\nCopyright 2025 A. Licensed under X."])
    }
}
