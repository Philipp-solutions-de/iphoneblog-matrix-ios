//
// Copyright 2025 Element Creations Ltd.
// Copyright 2023-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import MatrixRustSDK
import SwiftUI

nonisolated struct TimelineItemSender: Identifiable, Hashable {
    static let test = TimelineItemSender(id: "@test.matrix.org")
    
    let id: String
    let displayName: String?
    let isDisplayNameAmbiguous: Bool
    let avatarURL: URL?
    let status: UserStatus
    
    init(id: String,
         displayName: String? = nil,
         isDisplayNameAmbiguous: Bool = false,
         avatarURL: URL? = nil,
         status: UserStatus = .init()) {
        self.id = id
        self.displayName = displayName
        self.isDisplayNameAmbiguous = isDisplayNameAmbiguous
        self.avatarURL = avatarURL
        self.status = status
    }
    
    init(senderID: String, senderProfile: ProfileDetails) {
        // iphoneblog: a deleted account shows "Gelöschtes Konto" without a picture, whatever its
        // old member event says (ChatKitDeletedAccounts).
        if ChatKitDeletedAccounts.isDeleted(senderID) {
            self.init(id: senderID, displayName: ChatKitDeletedAccounts.anonName)
            return
        }
        switch senderProfile {
        case let .ready(displayName, isDisplayNameAmbiguous, avatarURL, status, call):
            self.init(id: senderID,
                      displayName: displayName,
                      isDisplayNameAmbiguous: isDisplayNameAmbiguous,
                      avatarURL: avatarURL.flatMap(URL.init(string:)),
                      status: .init(rustStatus: status, rustCall: call))
        default:
            // iphoneblog: the own name while the room has no profile for the writer yet, as on the
            // first comment of a discussion (ChatKitOwnProfile, ios#456).
            self.init(id: senderID,
                      displayName: ChatKitOwnProfile.name(for: senderID),
                      isDisplayNameAmbiguous: false,
                      avatarURL: nil)
        }
    }
    
    var disambiguatedDisplayName: String? {
        UserIDText.disambiguated(displayName, userID: id, ambiguous: isDisplayNameAmbiguous)
    }
}
