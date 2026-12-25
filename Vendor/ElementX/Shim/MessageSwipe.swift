//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Swipes on a message. Left offers the reactions (Alex's request, approved), modelled on Element
// X's SwipeRightAction. Right works as in Apple Mail (hub#145, Thorsten 2026-12-22): a short swipe
// leaves the row open with its buttons beside it, a tap on one acts; a swipe past half the row
// runs the first action at once. Outside a thread that is "Thread öffnen", with "Zitieren" next to
// it; inside a thread "Zitieren" alone. There is no setting for it. One row is open at a time;
// a tap on it, a swipe back, a scroll or a swipe on another row closes it. The thresholds are the
// Threads list's (ThreadSwipeMath).
// Two rules of ours: a swipe never starts within 30 pt of the screen's left edge, where the
// navigation's swipe-back lives, and only a mostly horizontal pan begins one, so scrolling stays
// scrolling. A haptic tick at the threshold; with Reduce Motion the row does not move or spring,
// the icons and buttons fade in over it.
// The swipe takes the whole row width, also the empty space beside a short message (approved
// 2026-11-20); taps and the long press stay on the message itself. The whole row moves, picture
// and name too, and the buttons grow out of the row's left edge, the edge of the message column,
// as in Mail (hub#210, Thorsten 2026-12-24).

import Compound
import SwiftUI
import UIKit

/// One button of the right swipe.
struct MessageSwipeAction: Identifiable {
    /// The button's accessibility identifier.
    let id: String
    let title: String
    let icon: KeyPath<CompoundIcons, Image>
    let color: Color
    /// Room for the icon and the word under it.
    let width: CGFloat
    let run: () -> Void
}

struct MessageSwipe<Trailing: View>: ViewModifier {
    private let actionThreshold = 50.0
    private let labelWidth = 50.0

    /// A pan under way.
    private struct Drag {
        /// Where the row stood when the pan began: 0, or the open row's offset.
        let start: CGFloat
        let width: CGFloat
        let touchY: CGFloat
        var x: CGFloat
        var passedThreshold = false
    }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: Drag?
    /// The row stands open, with its buttons at this height; per message, as cells are reused.
    @RowState private var openAt: CGFloat?
    private let feedback = UIImpactFeedbackGenerator(style: .medium)

    let isEnabled: () -> Bool
    /// The first is the one a full swipe runs; none, and the row does not move right. Asked for
    /// only while the row is swiped or open.
    let rightActions: () -> [MessageSwipeAction]
    /// How far the buttons may reach above a message too low for them.
    let roomAbove: CGFloat
    let trailing: () -> Trailing
    let swipedLeft: () -> Void

    private var xOffset: CGFloat { drag?.x ?? (openAt == nil ? 0 : reveal(rightActions())) }
    private var spring: Animation? { reduceMotion ? nil : .interactiveSpring().speed(0.5) }

    func body(content: Content) -> some View {
        let xOffset = xOffset
        content
            // Full width for the pan alone: the message's own tap and long press sit inside, on
            // its own area, so a tap beside a short message still does nothing.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // While open, a tap on the message closes the row instead of opening the thread.
            .overlay {
                if openAt != nil {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { MessageSwipeOpenRow.shared.close() }
                        .accessibilityHidden(true)
                }
            }
            .offset(x: reduceMotion ? 0 : xOffset)
            .animation(spring, value: xOffset)
            .overlay(alignment: .topLeading) {
                if xOffset > 0 {
                    buttons(rightActions(), xOffset: xOffset).animation(spring, value: xOffset)
                }
            }
            .overlay(alignment: .trailing) {
                trailing()
                    .frame(maxWidth: labelWidth)
                    .opacity(max(0, -xOffset) / actionThreshold)
                    .offset(x: reduceMotion ? 0 : labelWidth - min(max(0, -xOffset), labelWidth))
            }
            // The buttons are taller than a one-line message: over the reactions under it.
            .zIndex(xOffset > 0 ? 1 : 0)
            .gesture(HorizontalPan(edgeMargin: horizontalPanEdgeMargin, isEnabled: isEnabled) { pan, location in
                handle(pan, at: location)
            })
    }

    private func buttons(_ actions: [MessageSwipeAction], xOffset: CGFloat) -> some View {
        let reveal = reveal(actions)
        return GeometryReader { proxy in
            let frame = MessageSwipeMath.buttonFrame(rowHeight: proxy.size.height, touchY: drag?.touchY ?? openAt ?? 0, roomAbove: roomAbove)
            MessageSwipeButtons(actions: actions,
                                width: (reduceMotion ? reveal : xOffset) - MessageSwipeMath.gap,
                                isFull: drag?.passedThreshold == true)
                .frame(height: frame.height)
                .opacity(reduceMotion ? min(1, xOffset / reveal) : 1)
                .offset(y: frame.minY)
        }
    }

    private func reveal(_ actions: [MessageSwipeAction]) -> CGFloat { MessageSwipeMath.reveal(widths: actions.map(\.width)) }

    private func handle(_ pan: UIPanGestureRecognizer, at location: CGPoint) {
        switch pan.state {
        case .began:
            feedback.prepare()
            let start = xOffset
            if start == 0 { MessageSwipeOpenRow.shared.close() }
            drag = Drag(start: start, width: pan.view?.bounds.width ?? 0, touchY: openAt ?? location.y, x: start)
        case .changed:
            guard var drag else { return }
            let actions = rightActions()
            drag.x = MessageSwipeMath.offset(dx: pan.translation(in: nil).x, start: drag.start, width: drag.width, allowsRight: !actions.isEmpty)
            let past = drag.x < 0 ? drag.x < -actionThreshold
                : drag.x > 0 && MessageSwipeMath.outcome(offset: drag.x, width: drag.width, reveal: reveal(actions)) == .full
            if past, !drag.passedThreshold { feedback.impactOccurred() }
            drag.passedThreshold = past
            self.drag = drag
        case .ended:
            guard let drag else { return }
            self.drag = nil
            if drag.x < 0 {
                if drag.x < -actionThreshold { swipedLeft() }
                return
            }
            let actions = rightActions()
            switch MessageSwipeMath.outcome(offset: drag.x, width: drag.width, reveal: reveal(actions)) {
            case .full where !actions.isEmpty:
                MessageSwipeOpenRow.shared.close()
                actions[0].run()
            case .open where !actions.isEmpty:
                openAt = drag.touchY
                MessageSwipeOpenRow.shared.opened(over: pan.view) { openAt = nil }
            default:
                MessageSwipeOpenRow.shared.close()
            }
        default:
            drag = nil
        }
    }
}

/// The right swipe's buttons in the gap the message leaves. The first grows with the gap, and
/// takes all of it once letting go would run it, as in Mail.
private struct MessageSwipeButtons: View {
    let actions: [MessageSwipeAction]
    let width: CGFloat
    let isFull: Bool

    var body: some View {
        let others = actions.dropFirst().reduce(0) { $0 + $1.width + MessageSwipeMath.spacing }
        HStack(spacing: MessageSwipeMath.spacing) {
            ForEach(isFull ? Array(actions.prefix(1)) : actions) { action in
                Button {
                    MessageSwipeOpenRow.shared.close()
                    action.run()
                } label: {
                    VStack(spacing: 1) {
                        CompoundIcon(action.icon, size: .custom(16), relativeTo: .body)
                        Text(action.title).font(.system(size: 11, weight: .semibold)).lineLimit(1)
                    }
                    .dynamicTypeSize(.large) // the button keeps its size
                    .fixedSize()
                    .foregroundStyle(.white)
                    .frame(width: action.id == actions[0].id ? max(action.width, width - (isFull ? 0 : others)) : action.width)
                    .frame(maxHeight: .infinity)
                    .background(action.color, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(action.title)
                .accessibilityIdentifier(action.id)
            }
        }
        .frame(width: max(0, width), alignment: .leading)
        .clipped()
    }
}

/// The one message row that stands open. The rows do not observe it, so opening or closing one
/// redraws that row alone. A scroll of its timeline closes it, as in Mail.
final class MessageSwipeOpenRow: NSObject {
    static let shared = MessageSwipeOpenRow()
    private var closeRow: (() -> Void)?
    private weak var scroll: UIPanGestureRecognizer?

    func opened(over view: UIView?, close: @escaping () -> Void) {
        if closeRow == nil {
            var parent = view
            while let next = parent, !(next is UIScrollView) { parent = next.superview }
            scroll = (parent as? UIScrollView)?.panGestureRecognizer
            scroll?.addTarget(self, action: #selector(scrolled))
        }
        closeRow = close
    }

    func close() {
        scroll?.removeTarget(self, action: #selector(scrolled))
        scroll = nil
        let row = closeRow
        closeRow = nil
        row?()
    }

    @objc private func scrolled(_ pan: UIPanGestureRecognizer) {
        if pan.state == .began { close() }
    }
}

/// How far a row moves for a pan, and what letting go does (MessageSwipeTests).
nonisolated enum MessageSwipeMath {
    /// Letting go of a right swipe runs the first action, leaves the row open, or closes it.
    enum Outcome { case full, open, closed }

    /// Between two buttons, and between the last one and the message.
    static let spacing: CGFloat = 6
    static let gap: CGFloat = 8
    /// Half of a wide iPad row would be too far for a full swipe.
    static let widestRow: CGFloat = 480

    /// Right: with the finger, as Mail. Left: slower the further it goes (a circular ease-out, as
    /// Element X's swipe). An open row (`start`) only goes back to where it closes.
    static func offset(dx: CGFloat, start: CGFloat = 0, width: CGFloat, allowsRight: Bool) -> CGFloat {
        if start > 0 || dx > 0 { return allowsRight ? min(max(0, start + dx), width) : 0 }
        let travel: CGFloat = 1000, maxOffset: CGFloat = 100
        let normalised = min(-dx, travel) / travel
        return -sqrt((2 - normalised) * normalised) * maxOffset
    }

    /// The gap an open row leaves for buttons of these widths.
    static func reveal(widths: [CGFloat]) -> CGFloat {
        widths.isEmpty ? 0 : widths.reduce(0, +) + CGFloat(widths.count - 1) * spacing + gap
    }

    static func outcome(offset: CGFloat, width: CGFloat, reveal: CGFloat) -> Outcome {
        switch ThreadSwipeMath.outcome(offset: max(0, offset), width: min(width, widestRow), reveal: reveal) {
        case .swipedRight: .full
        case .open: .open
        case .swipedLeft, .closed: .closed
        }
    }

    /// The buttons' height and place on the message: as tall as it from 36 to 56 pt, at the finger
    /// on a long message, and on a one-line message reaching up first, where the cell has room.
    static func buttonFrame(rowHeight: CGFloat, touchY: CGFloat, roomAbove: CGFloat) -> (minY: CGFloat, height: CGFloat) {
        let height = min(max(rowHeight, 36), 56)
        guard rowHeight >= height else { return (-min(roomAbove, height - rowHeight), height) }
        return (min(max(0, touchY - height / 2), rowHeight - height), height)
    }
}

extension View {
    func messageSwipe(isEnabled: @escaping () -> Bool,
                      rightActions: @escaping () -> [MessageSwipeAction],
                      roomAbove: CGFloat,
                      trailing: @escaping () -> some View,
                      swipedLeft: @escaping () -> Void) -> some View {
        modifier(MessageSwipe(isEnabled: isEnabled, rightActions: rightActions, roomAbove: roomAbove,
                              trailing: trailing, swipedLeft: swipedLeft))
    }
}

/// The strip at the screen's left edge that belongs to the navigation's swipe-back.
let horizontalPanEdgeMargin: CGFloat = 30

/// A pan that begins only when it is mostly horizontal and starts away from the left edge.
/// Also the Threads list's swipe (ThreadRowSwipe).
struct HorizontalPan: UIGestureRecognizerRepresentable {
    let edgeMargin: CGFloat
    let isEnabled: () -> Bool
    /// The pan, and where the finger is in the row.
    let handle: (UIPanGestureRecognizer, CGPoint) -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator(edgeMargin: edgeMargin, isEnabled: isEnabled)
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let recognizer = UIPanGestureRecognizer()
        recognizer.delegate = context.coordinator
        return recognizer
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        handle(recognizer, context.converter.localLocation)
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
