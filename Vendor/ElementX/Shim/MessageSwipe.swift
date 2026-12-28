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
// 2026-11-20); taps and the long press stay on the message itself.
// Two views share the work (hub#210): the message recognises the pan (messageSwipePan), the whole
// row moves (messageSwipe), picture and name too, and its buttons fill the gap from the edge of
// the message column, as in Mail. The pan needs a frame as wide as the row; on the row itself that
// frame made every element in it, a quote's for example, as wide as the screen for VoiceOver.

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

/// Leads the message's pan to its row.
final class MessageSwipeLink {
    fileprivate var handle: ((UIPanGestureRecognizer, CGPoint) -> Void)?
}

/// The row's own space, in which the pan says where the finger is.
private nonisolated let messageSwipeRow = "messageSwipe.row"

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

    let link: MessageSwipeLink
    let isEnabled: () -> Bool
    /// The first is the one a full swipe runs; none, and the row does not move right. Asked for
    /// only while the row is swiped or open.
    let rightActions: () -> [MessageSwipeAction]
    let trailing: () -> Trailing
    let swipedLeft: () -> Void

    private var xOffset: CGFloat { drag?.x ?? (openAt == nil ? 0 : reveal(rightActions())) }
    private var spring: Animation? { reduceMotion ? nil : .interactiveSpring().speed(0.5) }

    func body(content: Content) -> some View {
        let xOffset = xOffset
        link.handle = handle
        return content
            // While open, a tap on the row closes it instead of opening the thread; a swipe back too.
            .overlay {
                if openAt != nil {
                    Color.clear.contentShape(Rectangle())
                        .onTapGesture { MessageSwipeOpenRow.shared.close() }
                        .modifier(MessageSwipePan(link: link, isEnabled: isEnabled))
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
            // Nothing over a row at rest: a view waiting there, even an invisible one, gives every
            // element in the row the row's frame for VoiceOver (ChatJumpFlash saw the same).
            .overlay(alignment: .trailing) {
                if xOffset < 0 {
                    trailing()
                        .frame(maxWidth: labelWidth)
                        .opacity(-xOffset / actionThreshold)
                        .offset(x: reduceMotion ? 0 : labelWidth - min(-xOffset, labelWidth))
                }
            }
            .coordinateSpace(.named(messageSwipeRow))
    }

    private func buttons(_ actions: [MessageSwipeAction], xOffset: CGFloat) -> some View {
        let reveal = reveal(actions)
        return GeometryReader { proxy in
            MessageSwipeButtons(actions: actions,
                                width: reduceMotion ? reveal : xOffset,
                                labelY: MessageSwipeMath.labelY(rowHeight: proxy.size.height, touchY: drag?.touchY ?? openAt ?? 0),
                                isFull: drag?.passedThreshold == true)
                .opacity(reduceMotion ? min(1, xOffset / reveal) : 1)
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

/// The message's part: it recognises the pan, over the row's full width.
private struct MessageSwipePan: ViewModifier {
    let link: MessageSwipeLink
    let isEnabled: () -> Bool

    func body(content: Content) -> some View {
        content
            // Full width for the pan alone: the message's own tap and long press sit inside, on
            // its own area, so a tap beside a short message still does nothing.
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(HorizontalPan(edgeMargin: horizontalPanEdgeMargin, space: .named(messageSwipeRow), isEnabled: isEnabled) { pan, location in
                link.handle?(pan, location)
            })
    }
}

/// The right swipe's buttons in the gap the row leaves, from the column's edge and as tall as the
/// row. The first grows with the gap, and takes all of it once letting go would run it, as in Mail.
private struct MessageSwipeButtons: View {
    let actions: [MessageSwipeAction]
    let width: CGFloat
    /// The words stand where the finger is, also on a message taller than the screen.
    let labelY: CGFloat
    let isFull: Bool

    var body: some View {
        let others = actions.dropFirst().reduce(0) { $0 + $1.width }
        HStack(spacing: 0) {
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
                    .frame(height: MessageSwipeMath.label)
                    .padding(.top, labelY - MessageSwipeMath.label / 2)
                    .frame(width: action.id == actions[0].id ? max(action.width, width - (isFull ? 0 : others)) : action.width)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .background(action.color)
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

    /// The height of a button's icon and word.
    static let label: CGFloat = 36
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
        widths.reduce(0, +)
    }

    static func outcome(offset: CGFloat, width: CGFloat, reveal: CGFloat) -> Outcome {
        switch ThreadSwipeMath.outcome(offset: max(0, offset), width: min(width, widestRow), reveal: reveal) {
        case .swipedRight: .full
        case .open: .open
        case .swipedLeft, .closed: .closed
        }
    }

    /// The middle of the buttons' words: at the finger, inside the row, and in a low row's middle.
    static func labelY(rowHeight: CGFloat, touchY: CGFloat) -> CGFloat {
        guard rowHeight > label else { return rowHeight / 2 }
        return min(max(label / 2, touchY), rowHeight - label / 2)
    }
}

extension View {
    /// On the row: it moves with the pan of `link`'s message.
    func messageSwipe(_ link: MessageSwipeLink,
                      isEnabled: @escaping () -> Bool,
                      rightActions: @escaping () -> [MessageSwipeAction],
                      trailing: @escaping () -> some View,
                      swipedLeft: @escaping () -> Void) -> some View {
        modifier(MessageSwipe(link: link, isEnabled: isEnabled, rightActions: rightActions,
                              trailing: trailing, swipedLeft: swipedLeft))
    }

    /// On the message inside that row: here a finger starts the swipe.
    func messageSwipePan(_ link: MessageSwipeLink, isEnabled: @escaping () -> Bool) -> some View {
        modifier(MessageSwipePan(link: link, isEnabled: isEnabled))
    }
}

/// The strip at the screen's left edge that belongs to the navigation's swipe-back.
let horizontalPanEdgeMargin: CGFloat = 30

/// A pan that begins only when it is mostly horizontal and starts away from the left edge.
/// Also the Threads list's swipe (ThreadRowSwipe).
struct HorizontalPan: UIGestureRecognizerRepresentable {
    let edgeMargin: CGFloat
    /// Where the finger's place is counted.
    var space: NamedCoordinateSpace?
    let isEnabled: () -> Bool
    /// The pan, and where the finger is.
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
        handle(recognizer, space.map { context.converter.location(in: $0) } ?? context.converter.localLocation)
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
