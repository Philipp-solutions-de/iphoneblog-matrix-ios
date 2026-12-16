//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Whether a window shows the wide layout (the iPad's), decided by the app's one rule (its
// LayoutMode, ios#389) and handed in at start. ChatKit's views ask `chatKitWide`, never the
// size class themselves.

import SwiftUI

public enum ChatKitLayout {
    /// Wide for a window of this width class. The app sets its rule once, before any ChatKit
    /// view shows; the default, the size class alone, is only for previews.
    nonisolated(unsafe) public static var isWide: @Sendable (UserInterfaceSizeClass?) -> Bool = { $0 == .regular }
}

extension EnvironmentValues {
    /// The wide layout for the window this view stands in (`ChatKitLayout.isWide`).
    nonisolated var chatKitWide: Bool { ChatKitLayout.isWide(horizontalSizeClass) }
}
