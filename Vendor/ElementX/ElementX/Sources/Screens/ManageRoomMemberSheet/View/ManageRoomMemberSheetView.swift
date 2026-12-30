//
// Copyright 2025 Element Creations Ltd.
// Copyright 2024-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ManageRoomMemberSheetView: View {
    @Bindable var context: ManageRoomMemberSheetViewModelType.Context
    
    var body: some View {
        Form {
            switch context.viewState.memberDetails {
            case .memberDetails(let member):
                AvatarHeaderView(member: member,
                                 avatarSize: .user(on: .memberDetails),
                                 mediaProvider: context.mediaProvider) { url in
                    context.send(viewAction: .displayAvatar(url))
                } footer: {
                    EmptyView()
                }
            case .loadingMemberDetails(let sender):
                AvatarHeaderView(sender: sender,
                                 avatarSize: .user(on: .memberDetails),
                                 mediaProvider: context.mediaProvider) { url in
                    context.send(viewAction: .displayAvatar(url))
                } footer: {
                    EmptyView()
                }
            }
            
            Section {
                // iphoneblog: under it a direct message, without the way through the profile (hub#241).
                ChatMemberRows(userID: context.viewState.memberDetails.id) {
                    ListRow(label: .default(title: L10n.screenBottomSheetManageRoomMemberMemberUserInfo,
                                            icon: \.userProfileSolid),
                            kind: .navigationLink {
                                context.send(viewAction: .displayDetails)
                            })
                            .accessibilityIdentifier(A11yIdentifiers.manageRoomMemberSheet.viewProfile)
                }
            }
            
            Section {
                if context.viewState.permissions.canKick, !context.viewState.isMemberBanned {
                    ListRow(label: .default(title: L10n.screenBottomSheetManageRoomMemberRemove,
                                            icon: \.close,
                                            role: .destructive),
                            kind: .button {
                                context.send(viewAction: .kick)
                            })
                            .disabled(context.viewState.isKickDisabled)
                }
                
                if context.viewState.permissions.canBan {
                    if !context.viewState.isMemberBanned {
                        ListRow(label: .default(title: L10n.screenBottomSheetManageRoomMemberBan,
                                                icon: \.block,
                                                role: .destructive),
                                kind: .button {
                                    context.send(viewAction: .ban)
                                })
                                .disabled(context.viewState.isBanUnbanDisabled)
                        // Kick permission is also needed to unban
                    } else if context.viewState.permissions.canKick {
                        ListRow(label: .default(title: L10n.screenBottomSheetManageRoomMemberUnban,
                                                icon: \.restart,
                                                role: .destructive),
                                kind: .button {
                                    context.send(viewAction: .unban)
                                })
                                .disabled(context.viewState.isBanUnbanDisabled)
                    }
                }
            }
        }
        .compoundList()
        .scrollBounceBehavior(.basedOnSize)
        .presentationDragIndicator(.visible)
        .presentationDetents([.large, .fraction(0.67)]) // Maybe find a way to use the ideal height somehow?
        .alert(item: $context.alertInfo)
        .interactiveQuickLook(item: $context.mediaPreviewItem, allowEditing: false)
    }
}
