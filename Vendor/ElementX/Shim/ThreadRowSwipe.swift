//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The Threads list's swipe (Thorsten, 2026-12-06: "Die Swipe-Gesten für Ausblenden und Anpinnen
// müssen weiter zur Mitte gehen, bevor sie aktiv werden … blendet versehentlich Threads aus").
// A short swipe only reveals the action, as a message's right swipe does (MessageSwipe): the row stays
// open with the button readable beside it, and a tap on the button acts. Only a swipe past half
// the row's width acts at once, with a haptic tick at that point. One row is open at a time; a
// tap on the open row, or a swipe back, closes it. Same pan rules as MessageSwipe (horizontal
// only, never from the screen's left edge).
//
// A side can hold several buttons: the ones for Stumm / Normal / Folgen beside "Gelesen" (concept
// "Punkt, Zahl, Stumm", 2026-12-24). They start at the screen's edge and the row moves with
// them, as in Apple Mail (hub#210). The long swipe runs the outermost one.

import SwiftUI
import UIKit

/// Which row is open, and to which side.
struct ThreadSwipeOpen: Equatable {
    enum Side { case leading, trailing }
    let id: String
    let side: Side
}

/// Where a pan ends up (ThreadRowSwipeTests): act, stay open to one side, or close.
nonisolated enum ThreadSwipeMath {
    enum Outcome: Equatable { case swipedRight, swipedLeft, open(leading: Bool), closed }

    /// Acting at once takes half the row, and never less than the button plus a margin.
    static func fullThreshold(width: CGFloat, reveal: CGFloat) -> CGFloat { max(width * 0.5, reveal + 40) }

    /// `button`: how wide a side counts as for opening it; nil: its whole reveal. A thread's row
    /// passes one button's width, so several or large ones ask for no longer swipe. The messages'
    /// swipe (MessageSwipe) passes nothing.
    static func outcome(offset: CGFloat, width: CGFloat, reveal: CGFloat, button: CGFloat? = nil) -> Outcome {
        let full = fullThreshold(width: width, reveal: reveal)
        if offset >= full { return .swipedRight }
        if offset <= -full { return .swipedLeft }
        let half = min(reveal, button ?? reveal) / 2
        if offset > half { return .open(leading: true) }
        if offset < -half { return .open(leading: false) }
        return .closed
    }
}

/// One button of a row's swipe.
struct ThreadSwipeAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let color: Color
    let run: () -> Void
}

struct ThreadRowSwipe: ViewModifier {
    let id: String
    @Binding var open: ThreadSwipeOpen?
    /// From the screen's edge inwards; none: no swipe to that side.
    let leading: [ThreadSwipeAction]
    let trailing: [ThreadSwipeAction]
    /// The list's margin beside the row, which the buttons fill up to the screen's edge.
    let margin: CGFloat
    /// One button alone gets room for its icon and word; several share less.
    @ScaledMetric(relativeTo: .caption) private var single: CGFloat = 104
    @ScaledMetric(relativeTo: .caption) private var several: CGFloat = 78

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat?
    @State private var start: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var passedFull = false
    private let feedback = UIImpactFeedbackGenerator(style: .medium)

    /// A row never moves further than leaves its start readable, however large the type is.
    private func reveal(_ side: ThreadSwipeOpen.Side) -> CGFloat {
        let count = side == .leading ? leading.count : trailing.count
        guard count > 0 else { return 0 }
        let wanted = count == 1 ? single : several * CGFloat(count)
        return width > 0 ? min(wanted, width * 0.7) : wanted
    }

    private var rest: CGFloat {
        guard let open, open.id == id else { return 0 }
        return open.side == .leading ? reveal(.leading) : -reveal(.trailing)
    }
    private var offset: CGFloat { drag ?? rest }
    private var spring: Animation? { reduceMotion || drag != nil ? nil : .spring(duration: 0.25) }

    func body(content: Content) -> some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            // While open, a tap on the row closes it instead of opening the thread.
            .overlay {
                if rest != 0 {
                    Color.clear.contentShape(Rectangle()).onTapGesture { open = nil }
                        .accessibilityHidden(true)
                }
            }
            .offset(x: offset)
            .background(alignment: .leading) {
                if offset > 0 { buttons(leading, side: .leading) }
            }
            .background(alignment: .trailing) {
                if offset < 0 { buttons(trailing, side: .trailing) }
            }
            .animation(spring, value: offset)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(HorizontalPan(edgeMargin: horizontalPanEdgeMargin, isEnabled: { true }) { pan, _ in
                handle(pan)
            })
    }

    /// The side's buttons, the first at the screen's edge. While the row is pulled past them the
    /// first one fills the rest: it is the one the long swipe runs.
    private func buttons(_ actions: [ThreadSwipeAction], side: ThreadSwipeOpen.Side) -> some View {
        let shown = abs(offset) + margin
        let each = reveal(side) / CGFloat(max(actions.count, 1))
        let inner = Array(actions.dropFirst())
        let first = max(shown - each * CGFloat(inner.count), min(shown, each + margin))
        let ordered = side == .leading ? actions : actions.reversed()
        return HStack(spacing: 0) {
            ForEach(ordered) { action in
                button(action, isFirst: action.id == actions.first?.id, side: side, label: each,
                       width: action.id == actions.first?.id ? first : each)
            }
        }
        .frame(width: shown, alignment: side == .leading ? .leading : .trailing)
        .clipped()
        .offset(x: side == .leading ? -margin : margin)
    }

    private func button(_ action: ThreadSwipeAction, isFirst: Bool, side: ThreadSwipeOpen.Side, label: CGFloat,
                        width: CGFloat) -> some View {
        Button {
            open = nil
            action.run()
        } label: {
            VStack(spacing: 3) {
                Image(systemName: action.symbol).font(.body.weight(.semibold))
                Text(action.title).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.6)
            }
            .dynamicTypeSize(...DynamicTypeSize.accessibility2)
            .foregroundStyle(.white)
            .padding(.horizontal, 4)
            .frame(width: label)
            // The margin at the screen's edge belongs to the button, not to its word.
            .padding(isFirst ? (side == .leading ? .leading : .trailing) : [], isFirst ? margin : 0)
            .frame(width: width, alignment: side == .leading ? .leading : .trailing)
            .frame(maxHeight: .infinity)
            .background(action.color)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("threads.swipe.\(action.id)")
    }

    private func handle(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            feedback.prepare()
            start = rest
            if open?.id != id { open = nil }
        case .changed:
            var x = start + pan.translation(in: nil).x
            if leading.isEmpty { x = min(0, x) }
            if trailing.isEmpty { x = max(0, x) }
            x = max(-width, min(width, x))
            drag = x
            let past = abs(x) >= ThreadSwipeMath.fullThreshold(width: width, reveal: reveal(x > 0 ? .leading : .trailing))
            if past, !passedFull { feedback.impactOccurred() }
            passedFull = past
        case .ended:
            let end = drag ?? rest
            let outcome = ThreadSwipeMath.outcome(offset: end, width: width, reveal: reveal(end > 0 ? .leading : .trailing), button: 104)
            finish()
            switch outcome {
            case .swipedRight: open = nil; leading.first?.run()
            case .swipedLeft: open = nil; trailing.first?.run()
            case .open(let leading): open = ThreadSwipeOpen(id: id, side: leading ? .leading : .trailing)
            case .closed: open = nil
            }
        default:
            finish()
        }
    }

    private func finish() {
        drag = nil
        passedFull = false
    }
}

extension View {
    func threadSwipe(id: String, open: Binding<ThreadSwipeOpen?>, margin: CGFloat,
                     leading: [ThreadSwipeAction], trailing: [ThreadSwipeAction]) -> some View {
        modifier(ThreadRowSwipe(id: id, open: open, leading: leading, trailing: trailing, margin: margin))
    }
}
