import IBChatKit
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
        XCTAssertTrue(LayoutMode.of(idiom: .pad, sizeClass: .regular).isWide)
        XCTAssertFalse(LayoutMode.of(idiom: .pad, sizeClass: .compact).isWide, "Split View's third, a narrow Stage Manager window")
        XCTAssertFalse(LayoutMode.of(idiom: .pad, sizeClass: nil).isWide, "before the window has a size class")
        XCTAssertFalse(LayoutMode.of(idiom: .phone, sizeClass: .regular).isWide, "an iPhone Pro Max in landscape (the episode video)")
        XCTAssertFalse(LayoutMode.of(idiom: .phone, sizeClass: .compact).isWide)
        XCTAssertFalse(LayoutMode.of(idiom: .mac, sizeClass: .regular).isWide)
    }

    /// ChatKit's iPad looks (the sender's name, the thread card's width, naming a thread from the
    /// list) follow the same rule, not the size class alone.
    func testChatKitAsksTheAppsRule() {
        _ = ChatScreens.element // sets the rule, as at app start
        for sizeClass in [UserInterfaceSizeClass.regular, .compact, nil] {
            XCTAssertEqual(ChatKitLayout.isWide(sizeClass), LayoutMode.of(sizeClass).isWide, "\(String(describing: sizeClass))")
        }
    }

    /// The wide tabs need the wide layout, a member and a session.
    func testWideTabsNeedAMemberSignedIn() {
        XCTAssertTrue(LayoutMode.wideTabs(.wide, member: true, signedIn: true))
        XCTAssertFalse(LayoutMode.wideTabs(.wide, member: false, signedIn: true), "a reader without #one keeps the iPhone's tabs")
        XCTAssertFalse(LayoutMode.wideTabs(.wide, member: true, signedIn: false))
        XCTAssertFalse(LayoutMode.wideTabs(.compact, member: true, signedIn: true))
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
