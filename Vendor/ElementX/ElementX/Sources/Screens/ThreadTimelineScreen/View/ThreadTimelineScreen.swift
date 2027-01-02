//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Compound
import SwiftUI

struct ThreadTimelineScreen: View {
    @ObservedObject private var context: ThreadTimelineScreenViewModelType.Context
    @ObservedObject private var timelineContext: TimelineViewModelType.Context
    private let composerToolbar: ComposerToolbar
    /// iphoneblog: the article discussion draws its own header above the thread.
    @Environment(\.chatThreadHeaderHidden) private var headerHidden
    @State private var composerHeight: CGFloat = 0
    @State private var composerTop: CGFloat? // iPhoneBlog: chatComposerTop
    @Environment(\.chatTimelineTopFade) private var topFade // iPhoneBlog: the iPad card's soft top
    
    init(context: ThreadTimelineScreenViewModelType.Context,
         timelineContext: TimelineViewModelType.Context,
         composerToolbar: ComposerToolbar) {
        self.context = context
        self.timelineContext = timelineContext
        self.composerToolbar = composerToolbar
    }
    
    var body: some View {
        TimelineView(timelineContext: timelineContext)
            .environment(\.chatTimelineBottomInset, composerHeight)
            .environment(\.chatComposerTop, composerTop)
            .modifier(ChatTimelineTopFade(height: topFade))
            .background(.compound.bgCanvasDefault)
            .toolbarRole(RoomHeaderView.toolbarRole)
            .fixesTitleViewOnCancelledPop()
            .navigationTitle(headerHidden ? "" : L10n.commonThread)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { toolbar }
            .toolbarBackground(.visible, for: .navigationBar) // Fix the toolbar's background.
            .navigationBarBackButtonHidden(isMessageSelectionActive)
            .timelineMediaPreview(viewModel: $context.mediaPreviewViewModel)
            .overlay(alignment: .top) {
                FloatingDateBadge(dateText: timelineContext.floatingDate?.formattedDateSeparator()) {
                    timelineContext.send(viewAction: .scrollToFirstItemForCurrentDate)
                }
                .accessibilityIdentifier("room.floatingDate") // iPhoneBlog
                .chatFloatingDatePlace() // iPhoneBlog: below the iPad card's corner (ios#676)
            }
            .overlay(alignment: .bottom) {
                // iPhoneBlog: "Zum Ende springen" and "Zum ersten Neuen", as in a room.
                ChatTimelineButtons(context: timelineContext)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 0) {
                    composer
                        .padding(.top, 8)
                        .modifier(ChatComposerGround())
                        .modifier(ChatComposerNoticePlace()) // iPhoneBlog: "Keine Verbindung" (ios#610)
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { composerHeight = $0 }
                        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).minY } action: { composerTop = $0 }
                        .environmentObject(timelineContext)
                        .environment(\.timelineContext, timelineContext)
                        // Make sure the reply header honours the hideTimelineMedia setting too.
                        .environment(\.shouldAutomaticallyLoadImages, !timelineContext.viewState.hideTimelineMedia)
                        .collapsedInPlace(isMessageSelectionActive)
                    
                    if isMessageSelectionActive {
                        TimelineMessageSelectionActionBar(context: timelineContext)
                    }
                }
            }
            .particleEffect(timelineContext.viewState.particleEffect)
    }
    
    private var isMessageSelectionActive: Bool {
        timelineContext.viewState.messageSelection.isActive
    }
    
    @ViewBuilder
    private var composer: some View {
        if context.viewState.canSendMessage {
            composerToolbar
        } else {
            ComposerDisabledView()
        }
    }
    
    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        // .principal + .primaryAction works better than .navigation leading + trailing
        // as the latter disables interaction in the action button for rooms with long names
        if !headerHidden {
        ToolbarItem(placement: .principal) {
            RoomHeaderView(roomName: L10n.commonThread,
                           roomSubtitle: context.viewState.roomTitle,
                           roomAvatar: context.viewState.roomAvatar,
                           dmRecipientDetails: context.viewState.dmRecipientDetails,
                           roomHistorySharingState: context.viewState.roomHistorySharingState,
                           mediaProvider: context.mediaProvider) {
                // There is no action but the iOS 26 designs have it looking like a button.
            }
        }
        }
        
        if isMessageSelectionActive {
            TimelineMessageSelectionToolbar {
                timelineContext.send(viewAction: .clearMessageSelection)
            }
        }
    }
}
