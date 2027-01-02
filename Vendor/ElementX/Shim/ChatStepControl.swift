//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Stumm / Normal / Folgen where the reader sets it: in the menus of a room and a thread, and the
// small sign beside a name that is not on Normal (ChatSteps).

import SwiftUI

/// The three steps as one choice in a menu, the current one checked. "Stumm durch den Raum" as its
/// heading says where a thread's silence comes from.
public struct ChatStepPicker: View {
    let step: ChatStep?
    let throughRoom: Bool
    let steps: [ChatStep]
    let set: (ChatStep) -> Void

    public nonisolated static let throughRoomTitle = "Stumm durch den Raum"

    /// The steps of a conversation of two: every message there is meant for the reader, so there is
    /// no Normal between them.
    public nonisolated static let conversationSteps: [ChatStep] = [.followed, .muted]

    /// `step` nil: not read yet, greyed out.
    public init(step: ChatStep?, throughRoom: Bool = false, steps: [ChatStep] = ChatStep.allCases, set: @escaping (ChatStep) -> Void) {
        self.step = step
        self.throughRoom = throughRoom
        self.steps = steps
        self.set = set
    }

    /// For a thread, as `ChatSteps` has it.
    public init(thread: ChatSteps.ThreadStep?, set: @escaping (ChatStep) -> Void) {
        self.init(step: thread?.step, throughRoom: thread?.throughRoom == true, set: set)
    }

    // Toggles, not an inline Picker: with the Picker the menu dropped its section's heading, and a
    // menu open while the thread loads never got its "Thread benennen" (24.12.2026, on iOS 27).
    public var body: some View {
        Group {
            if throughRoom {
                Section(Self.throughRoomTitle) { choices }
            } else {
                Section { choices }
            }
        }
        .disabled(step == nil)
    }

    private var choices: some View {
        ForEach(steps, id: \.self) { choice in
            // A tap on the current step chooses it again, which `ChatSteps.choose` ignores.
            Toggle(isOn: Binding(get: { choice == step }, set: { _ in set(choice) })) {
                Label(choice.title, systemImage: choice.symbol)
            }
        }
    }
}

/// The sign of a room or thread that is not on Normal; nothing on Normal or while unknown.
public struct ChatStepSign: View {
    let step: ChatStep?
    @ScaledMetric(relativeTo: .caption) private var size: CGFloat = 12

    public init(step: ChatStep?) { self.step = step }

    public var body: some View {
        if let step, step != .normal {
            Image(systemName: step.symbol)
                .font(.system(size: size, weight: .semibold))
                .accessibilityHidden(true)
        }
    }

    /// What VoiceOver adds to the name; nil on Normal.
    public nonisolated static func spoken(_ step: ChatStep?, throughRoom: Bool = false) -> String? {
        switch step {
        case .muted?: throughRoom ? ChatStepPicker.throughRoomTitle : ChatStep.muted.title
        case .followed?: "Du folgst"
        default: nil
        }
    }
}
