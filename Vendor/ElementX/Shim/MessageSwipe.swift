//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Swipes on a message (Alex's request, approved): right answers in the thread, left offers the
// reactions. Modelled on Element X's SwipeRightAction, in both directions, with two rules of
// ours: a swipe never starts within 30 pt of the screen's left edge, where the navigation's
// swipe-back lives, and only a mostly horizontal pan begins one, so scrolling stays scrolling.
// A haptic tick at the threshold; with Reduce Motion the row does not move or spring.
// The swipe takes the whole row width, also the empty space beside a short message (approved
// 2026-11-20); taps and the long press stay on the message itself.

import SwiftUI
import UIKit

struct MessageSwipe<Leading: View, Trailing: View>: ViewModifier {
    private let actionThreshold = 50.0
    private let maxOffset = 100.0
    private let travel = 1000.0
    static var edgeMargin: CGFloat { 30 }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var xOffset = 0.0
    @State private var passedThreshold = false
    private let feedback = UIImpactFeedbackGenerator(style: .medium)

    let isEnabled: () -> Bool
    /// False inside a thread (Philip, 2026-11-18): the row does not move right and shows no icon.
    var allowsRight: () -> Bool = { true }
    /// The left swipe's action only while it would do something (the Threads list's "Gelesen").
    var allowsLeft: () -> Bool = { true }
    /// Coloured bands that fill the gap the row leaves, as in Mail (the Threads list,
    /// 2026-12-05: "deutlich auffälliger"); none for messages.
    var bands: (leading: Color, trailing: Color)? = nil
    /// The room an action's icon and word get beside the row.
    var labelWidth: CGFloat = 50
    let leading: () -> Leading
    let trailing: () -> Trailing
    let swipedRight: () -> Void
    let swipedLeft: () -> Void

    func body(content: Content) -> some View {
        content
            // Full width for the pan alone: the message's own tap and long press sit inside, on
            // its own area, so a tap beside a short message still does nothing.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .offset(x: reduceMotion ? 0 : xOffset)
            .animation(reduceMotion ? nil : .interactiveSpring().speed(0.5), value: xOffset)
            .background(alignment: .leading) {
                if let bands { bands.leading.frame(width: max(0, xOffset)).animation(reduceMotion ? nil : .interactiveSpring().speed(0.5), value: xOffset) }
            }
            .background(alignment: .trailing) {
                if let bands { bands.trailing.frame(width: max(0, -xOffset)).animation(reduceMotion ? nil : .interactiveSpring().speed(0.5), value: xOffset) }
            }
            .overlay(alignment: .leading) {
                leading()
                    .frame(maxWidth: labelWidth)
                    .opacity(max(0, xOffset) / actionThreshold)
                    .offset(x: reduceMotion ? 0 : -labelWidth + min(max(0, xOffset), labelWidth))
            }
            .overlay(alignment: .trailing) {
                trailing()
                    .frame(maxWidth: labelWidth)
                    .opacity(max(0, -xOffset) / actionThreshold)
                    .offset(x: reduceMotion ? 0 : labelWidth - min(max(0, -xOffset), labelWidth))
            }
            .gesture(HorizontalPan(edgeMargin: Self.edgeMargin, isEnabled: isEnabled) { recognizer in
                switch recognizer.state {
                case .began:
                    feedback.prepare()
                case .ended:
                    if xOffset > actionThreshold, allowsRight() { swipedRight() }
                    if xOffset < -actionThreshold, allowsLeft() { swipedLeft() }
                    reset()
                case .cancelled, .failed:
                    reset()
                default:
                    let dx = recognizer.translation(in: nil).x
                    xOffset = MessageSwipeMath.offset(dx: dx, travel: travel, maxOffset: maxOffset, allowsRight: allowsRight())
                    if !allowsLeft() { xOffset = max(0, xOffset) }
                    let past = abs(xOffset) > actionThreshold
                    if past, !passedThreshold { feedback.impactOccurred() }
                    passedThreshold = past
                }
            })
    }

    private func reset() {
        xOffset = 0
        passedThreshold = false
    }
}

/// How far a row moves for a pan of `dx` points (MessageSwipeTests).
public enum MessageSwipeMath {
    /// Slower the further it goes (a circular ease-out, as Element X's swipe); never to the right
    /// when the right swipe is off (inside a thread), so no icon shows there.
    nonisolated public static func offset(dx: CGFloat, travel: CGFloat = 1000, maxOffset: CGFloat = 100, allowsRight: Bool) -> CGFloat {
        let normalised = max(-travel, min(dx, travel)) / travel
        let eased = sqrt((2 - abs(normalised)) * abs(normalised)) * (normalised < 0 ? -1 : 1)
        return allowsRight ? eased * maxOffset : min(0, eased * maxOffset)
    }
}

extension View {
    func messageSwipe(isEnabled: @escaping () -> Bool,
                      allowsRight: @escaping () -> Bool = { true },
                      allowsLeft: @escaping () -> Bool = { true },
                      bands: (leading: Color, trailing: Color)? = nil,
                      labelWidth: CGFloat = 50,
                      leading: @escaping () -> some View,
                      trailing: @escaping () -> some View,
                      swipedRight: @escaping () -> Void,
                      swipedLeft: @escaping () -> Void) -> some View {
        modifier(MessageSwipe(isEnabled: isEnabled, allowsRight: allowsRight, allowsLeft: allowsLeft, bands: bands,
                              labelWidth: labelWidth, leading: leading, trailing: trailing,
                              swipedRight: swipedRight, swipedLeft: swipedLeft))
    }
}

/// A pan that begins only when it is mostly horizontal and starts away from the left edge.
/// Also the Threads list's swipe (ThreadRowSwipe).
struct HorizontalPan: UIGestureRecognizerRepresentable {
    let edgeMargin: CGFloat
    let isEnabled: () -> Bool
    let handle: (UIPanGestureRecognizer) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(edgeMargin: edgeMargin, isEnabled: isEnabled)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        handle(recognizer)
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        let edgeMargin: CGFloat
        let isEnabled: () -> Bool

        init(edgeMargin: CGFloat, isEnabled: @escaping () -> Bool) {
            self.edgeMargin = edgeMargin
            self.isEnabled = isEnabled
        }

        /// A touch that lands at the screen's left edge belongs to the navigation's swipe-back.
        /// Checked where the finger lands: by the time the pan would begin, it has already moved
        /// past the margin. Since the row takes the full width (2026-11-20), such a touch reaches
        /// the row, and the pan took the back swipe in a thread (DiscussionUITests).
        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
            touch.location(in: nil).x > edgeMargin
        }

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer, isEnabled() else { return false }
            let start = pan.location(in: nil)
            let velocity = pan.velocity(in: nil)
            return start.x > edgeMargin && abs(velocity.x) > abs(velocity.y) * 1.5
        }

        func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                               shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
            false
        }
    }
}
