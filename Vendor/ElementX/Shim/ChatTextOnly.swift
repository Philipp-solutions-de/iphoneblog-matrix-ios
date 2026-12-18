//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import Foundation

/// Rooms where only text may be sent (the Blog room's discussions; #bugs, 2026-12-07): the
/// composer has no + menu (Fotos, Dateien, Kamera, GIFs aus dem Chat, Formatierung), and a
/// pasted or dropped picture or file is not taken. The app says which rooms (`isTextOnly`).
public enum ChatTextOnly {
    /// The account's answer: whether a room (and its threads) takes text only.
    public static func isTextOnly(_ roomID: String) -> Bool {
        ChatKitAccount.host?.isTextOnly(roomID: roomID) ?? false
    }
    /// The hint when a picture or file is pasted or dropped there.
    public static let hint = "In Blog-Diskussionen geht nur Text."
    /// Shows `hint` the app's way (its notice).
    public static func showHint() {
        ChatKitAccount.host?.showMessage(hint)
    }
}
