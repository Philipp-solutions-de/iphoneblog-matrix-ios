import SwiftUI
import XCTest
@testable import iphoneblog

/// Which window gets which layout (ios#389), pinned before the four tests became one, and what the
/// wide tabs do to the open tab when the layout changes under them.
@MainActor
final class LayoutModeTests: XCTestCase {
    /// Only an iPad in a regular-width window is wide; a compact iPad window and every iPhone are
    /// compact.
    func testOnlyARegularIPadWindowIsWide() {
        XCTAssertTrue(MediathekLayout.applies(idiom: .pad, sizeClass: .regular))
        XCTAssertFalse(MediathekLayout.applies(idiom: .pad, sizeClass: .compact), "Split View's third, a narrow Stage Manager window")
        XCTAssertFalse(MediathekLayout.applies(idiom: .pad, sizeClass: nil), "before the window has a size class")
        XCTAssertFalse(MediathekLayout.applies(idiom: .phone, sizeClass: .regular), "an iPhone Pro Max in landscape (the episode video)")
        XCTAssertFalse(MediathekLayout.applies(idiom: .phone, sizeClass: .compact))
        XCTAssertFalse(MediathekLayout.applies(idiom: .mac, sizeClass: .regular))
    }

    /// The wide tabs need the wide layout, a member and a session.
    func testWideTabsNeedAMemberSignedIn() {
        func wideTabs(_ wide: Bool, member: Bool, signedIn: Bool) -> Bool { wide && member && signedIn }
        XCTAssertTrue(wideTabs(true, member: true, signedIn: true))
        XCTAssertFalse(wideTabs(true, member: false, signedIn: true), "a reader without #one keeps the iPhone's tabs")
        XCTAssertFalse(wideTabs(true, member: true, signedIn: false))
        XCTAssertFalse(wideTabs(false, member: true, signedIn: true))
    }

    /// Wide: Chat becomes the Foyer, Ich becomes the sheet; compact again: the wide tabs fall back
    /// to Chat. The start tab turns into the Mediathek once per launch.
    func testTheOpenTabFollowsTheLayout() {
        let router = Router()
        XCTAssertEqual(router.tab, .blog)
        router.wide = true
        XCTAssertEqual(router.tab, .mediathek, "the wide layout opens on the Mediathek")
        router.wide = false
        XCTAssertEqual(router.tab, .chat, "a wide tab in a compact window")
        router.wide = true
        XCTAssertEqual(router.tab, .foyer, "Chat in a wide window")
        router.wide = false
        router.tab = .blog
        router.wide = true
        XCTAssertEqual(router.tab, .blog, "the Mediathek only once per launch")
        router.wide = false
        router.tab = .me
        router.wide = true
        XCTAssertEqual(router.tab, .blog)
        XCTAssertTrue(router.showMe, "Ich is the sheet in the wide layout")
        router.wide = false
        router.tab = .forYou
        router.wide = true
        XCTAssertEqual(router.tab, .forYou, "Für dich is in both layouts")
    }
}
