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

    var isWide: Bool { self == .wide }

    /// The rule, in one place. When the window's width must decide too (the iPad mini's widths,
    /// ios#424 and ios#448), it enters here and in `EnvironmentValues.layoutMode`, and every view
    /// and ChatKit follow.
    static func of(idiom: UIUserInterfaceIdiom, sizeClass: UserInterfaceSizeClass?) -> LayoutMode {
        idiom == .pad && sizeClass == .regular && !forcedCompact ? .wide : .compact
    }

    /// The same, for this device and a window of this size class.
    static func of(_ sizeClass: UserInterfaceSizeClass?) -> LayoutMode {
        of(idiom: idiom, sizeClass: sizeClass)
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
    /// where the view stands, so it is right in sheets and in UIKit-hosted views too.
    var layoutMode: LayoutMode { LayoutMode.of(horizontalSizeClass) }
}
