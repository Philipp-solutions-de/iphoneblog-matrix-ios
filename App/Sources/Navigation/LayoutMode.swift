import SwiftUI
import UIKit

/// The one answer to "which layout does this window get" (ios#389): compact (every iPhone, and an
/// iPad window as narrow as Split View's third or a narrow Stage Manager window) or wide (an
/// iPad's full screen in either orientation, the larger Split View half, a wide Stage Manager
/// window). Views read it as `@Environment(\.layoutMode)`, never the size class or the idiom;
/// ChatKit gets the same rule through `ChatKitLayout` (set in ElementXChatScreens).
///
/// The wide tabs (Foyer, Threads, Mediathek in place of "one") also need a member signed in:
/// `wideTabs`, kept in `Router.wide`.
enum LayoutMode: Equatable {
    case compact
    case wide
    /// Wide, in a window narrower than `narrowBelow`: an iPad mini in portrait (744 pt). The wide
    /// tabs as on every iPad, with the widths that window needs (ios#424, ios#448).
    case wideNarrow

    var isWide: Bool { self != .compact }

    /// A wide window under this width is `wideNarrow`. Only the iPad mini's portrait (744 pt) is;
    /// the next, an 11-inch iPad's portrait, is 820 to 834 pt and keeps the widths it had.
    static let narrowBelow: CGFloat = 800

    /// The rule, in one place: the size class and the idiom say compact or wide, the window's
    /// width (nil before it is measured) says whether wide is narrow. Every view and ChatKit
    /// follow; ChatKit asks only compact or wide.
    static func of(idiom: UIUserInterfaceIdiom, sizeClass: UserInterfaceSizeClass?, width: CGFloat? = nil) -> LayoutMode {
        guard idiom == .pad && sizeClass == .regular && !forcedCompact else { return .compact }
        if let width, width > 0, width < narrowBelow { return .wideNarrow }
        return .wide
    }

    /// The same, for this device and a window of this size class and width.
    static func of(_ sizeClass: UserInterfaceSizeClass?, width: CGFloat? = nil) -> LayoutMode {
        of(idiom: idiom, sizeClass: sizeClass, width: width)
    }

    /// The share of the row a list's sidebar takes beside its item in a narrow window: 40 to 60
    /// (ios#424, the reporter's "Sidebar 40%"). Wider windows keep each list's own width.
    static let narrowSidebarShare: CGFloat = 0.4

    /// The width of a list beside its item (Foyer, Threads, Für dich: `WideListDetail`), in a row
    /// of `row` points that holds both: the list's own width, but in a narrow window 40 % of the
    /// row. An icon rail (`folded`) keeps its width everywhere.
    func sidebarWidth(_ own: CGFloat, row: CGFloat, folded: Bool = false) -> CGFloat {
        guard self == .wideNarrow, !folded, row > 0 else { return own }
        return (row * Self.narrowSidebarShare).rounded()
    }

    /// The wide layout with a member signed in: the wide tabs (`Router.wide`, set by MainView).
    static func wideTabs(_ layout: LayoutMode, member: Bool, signedIn: Bool) -> Bool {
        layout.isWide && member && signedIn
    }

    /// This device's idiom, read once.
    static let idiom: UIUserInterfaceIdiom = UIDevice.current.userInterfaceIdiom

    /// The device, not the window: for what an iPad has in any window (the floating tab bar at
    /// the top, rotation, the card grey behind dark lists, insets inside the Ich sheet, which
    /// reports a compact width). Everything about the layout asks `LayoutMode` instead.
    static var onPad: Bool { idiom == .pad }

    #if DEBUG
    /// UI tests: IPHONEBLOG_FORCE_COMPACT_WIDTH=1 makes the window compact, as a Split View third or a
    /// narrow Stage Manager window would.
    static let forcedCompact = ProcessInfo.processInfo.environment["IPHONEBLOG_FORCE_COMPACT_WIDTH"] == "1"
    #else
    static let forcedCompact = false
    #endif
}

extension EnvironmentValues {
    /// The layout of the window this view stands in (`LayoutMode`). Derived from the size class
    /// where the view stands, so it is right in sheets and in UIKit-hosted views too, and from the
    /// window's width that MainView measures.
    var layoutMode: LayoutMode { LayoutMode.of(horizontalSizeClass, width: windowWidth) }

    /// The width of the app's window, measured by MainView; nil before that and outside it.
    /// Read through `layoutMode`, not on its own.
    @Entry var windowWidth: CGFloat?
}
