//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The app's notice above the input field (ios#610): "Keine Verbindung" lay over the newest message and
// the field, whatever was below it. Now it stands in the composer's own block, between the messages and
// the field, and the timeline ends above both: the block's height is the table's bottom inset already
// (`chatTimelineBottomInset`, `chatComposerTop`). The newest message stays in sight that way, and the
// text of a reader further up does not move.

import SwiftUI

/// What the app shows there, and whether a screen on show has the place for it.
@MainActor
public final class ChatComposerNotice: ObservableObject {
    public static let shared = ChatComposerNotice()

    /// The app's notice; empty while there is nothing to say. Set once, at the app's start.
    public var view: () -> AnyView = { AnyView(EmptyView()) }
    /// An input field is on screen, with the notice above it: no other place shows it then.
    @Published public private(set) var isInPlace = false

    private var places: Set<UUID> = []

    func appeared(_ place: UUID) { places.insert(place); update() }
    func disappeared(_ place: UUID) { places.remove(place); update() }

    private func update() {
        if isInPlace == places.isEmpty { isInPlace.toggle() }
    }
}

public extension EnvironmentValues {
    /// Another input field on screen has the notice: the iPad's thread beside its room.
    @Entry var chatNoticeIsBeside = false
}

/// The place above a composer, one part with it for the timeline's inset.
struct ChatComposerNoticePlace: ViewModifier {
    @Environment(\.chatNoticeIsBeside) private var isBeside
    @State private var place = UUID()

    func body(content: Content) -> some View {
        VStack(spacing: 0) {
            // Gone at once: fading, it would lie over the field, whose block is lower by then.
            if !isBeside { ChatComposerNotice.shared.view().transition(.identity) }
            content
        }
        .onAppear { ChatComposerNotice.shared.appeared(place) }
        .onDisappear { ChatComposerNotice.shared.disappeared(place) }
    }
}
