//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// "Rückgängig" after a room or a thread was set to Stumm. Muting is one swipe or tap away, and what
// is muted leaves or folds away in "Threads", so a short notice says so and takes it back. The
// words and the look are ios#557's (written for "Ausblenden", which Stumm replaces). The app shows
// `ChatStepNoticeBar` once, over every tab.

import SwiftUI
import UIKit

@MainActor
public final class ChatStepNotice: ObservableObject {
    public static let shared = ChatStepNotice()

    struct Notice: Identifiable {
        let id = UUID()
        let text: String
        /// Nil for a notice that something failed: nothing to undo.
        let undo: (() -> Void)?
        /// Called once the notice is gone and nothing was taken back: the choice stands.
        var stands: (() -> Void)?
    }

    nonisolated static let roomText = "Raum ist stumm. Seine Threads stehen auch nicht mehr unter Threads."
    nonisolated static let threadText = "Thread ist stumm."
    #if DIRECT_MESSAGES
    nonisolated static let conversationText = "Gespräch ist stumm."
    #else
    nonisolated static let conversationText = ""
    #endif
    nonisolated static let failedText = "Das ließ sich gerade nicht ändern."

    @Published private(set) var current: Notice?
    private var expiry: Task<Void, Never>?
    /// Longer while VoiceOver reads, so the button can be reached.
    var duration: () -> TimeInterval = { UIAccessibility.isVoiceOverRunning ? 15 : 6 }
    var announce: (String) -> Void = { UIAccessibility.post(notification: .announcement, argument: $0) }

    init() {}

    /// The account did not take a choice, and the control is back where it was.
    public func didFail() { show(.init(text: Self.failedText, undo: nil), spoken: Self.failedText) }

    func didMute(_ text: String, undo: @escaping () -> Void, stands: (() -> Void)? = nil) {
        show(.init(text: text, undo: undo, stands: stands), spoken: text + " Rückgängig ist möglich.")
    }

    func undo() {
        let undo = current?.undo
        expiry?.cancel()
        current = nil
        undo?()
    }

    public func dismiss() {
        expiry?.cancel()
        leave(for: nil)
    }

    /// The notice goes, or another one takes its place, without "Rückgängig".
    private func leave(for next: Notice?) {
        let stands = current?.stands
        current = next
        stands?()
    }

    private func show(_ notice: Notice, spoken: String) {
        expiry?.cancel()
        leave(for: notice)
        announce(spoken)
        let seconds = duration()
        expiry = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled, self?.current?.id == notice.id else { return }
            self?.leave(for: nil)
        }
    }
}

/// The words, and "Rückgängig" where there is something to take back; under each other in large type.
public struct ChatStepNoticeBar: View {
    @ObservedObject private var notice = ChatStepNotice.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    public init() {}

    public var body: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 14))
        ZStack {
            if let current = notice.current {
                layout {
                    Text(current.text)
                        .font(.subheadline.weight(.semibold))
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("step.notice.text")
                    if current.undo != nil {
                        Spacer(minLength: 0)
                        Button("Rückgängig") { notice.undo() }
                            .font(.subheadline.weight(.bold))
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                            .accessibilityIdentifier("step.notice.undo")
                    }
                }
                .foregroundStyle(Color(uiColor: .systemBackground))
                .padding(.horizontal, 18)
                .padding(.vertical, current.undo == nil ? 13 : 5)
                .frame(maxWidth: 480)
                .fixedSize(horizontal: false, vertical: true)
                // Opaque: what lies behind must not show through the words.
                .background(Color(uiColor: .label), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 10, y: 3)
                .padding(.horizontal, 16)
                .transition(reduceMotion ? .opacity : .move(edge: .bottom).combined(with: .opacity))
                .accessibilityElement(children: .contain)
                .accessibilityIdentifier("step.notice")
            }
        }
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .snappy, value: notice.current?.id)
    }
}
