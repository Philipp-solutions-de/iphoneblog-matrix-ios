//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The Threads list's swipe (Thorsten, 2026-12-06: "Die Swipe-Gesten für Ausblenden und Anpinnen
// müssen weiter zur Mitte gehen, bevor sie aktiv werden … blendet versehentlich Threads aus").
// Unlike a message's swipe (MessageSwipe), a short swipe only reveals the action: the row stays
// open with the button readable beside it, and a tap on the button acts. Only a swipe past half
// the row's width acts at once, with a haptic tick at that point. One row is open at a time; a
// tap on the open row, or a swipe back, closes it. Same pan rules as MessageSwipe (horizontal
// only, never from the screen's left edge).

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

    static func outcome(offset: CGFloat, width: CGFloat, reveal: CGFloat) -> Outcome {
        let full = fullThreshold(width: width, reveal: reveal)
        if offset >= full { return .swipedRight }
        if offset <= -full { return .swipedLeft }
        if offset > reveal / 2 { return .open(leading: true) }
        if offset < -reveal / 2 { return .open(leading: false) }
        return .closed
    }
}

struct ThreadRowSwipe<Leading: View, Trailing: View>: ViewModifier {
    let id: String
    @Binding var open: ThreadSwipeOpen?
    let allowsRight: () -> Bool
    let bands: (leading: Color, trailing: Color)
    /// How much of the row a revealed button takes: room for its icon and word.
    var reveal: CGFloat = 104
    let leading: () -> Leading
    let trailing: () -> Trailing
    let swipedRight: () -> Void
    let swipedLeft: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drag: CGFloat?
    @State private var start: CGFloat = 0
    @State private var width: CGFloat = 0
    @State private var passedFull = false
    private let feedback = UIImpactFeedbackGenerator(style: .medium)

    private var rest: CGFloat {
        guard let open, open.id == id else { return 0 }
        return open.side == .leading ? reveal : -reveal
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
                if offset > 0 { band(bands.leading, label: leading(), side: .leading, act: swipedRight) }
            }
            .background(alignment: .trailing) {
                if offset < 0 { band(bands.trailing, label: trailing(), side: .trailing, act: swipedLeft) }
            }
            .animation(spring, value: offset)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
            .gesture(HorizontalPan(edgeMargin: MessageSwipe<EmptyView, EmptyView>.edgeMargin, isEnabled: { true }) { pan in
                handle(pan)
            })
    }

    private func band(_ color: Color, label: some View, side: ThreadSwipeOpen.Side, act: @escaping () -> Void) -> some View {
        Button {
            open = nil
            act()
        } label: {
            ZStack(alignment: side == .leading ? .leading : .trailing) {
                color
                label.frame(width: reveal)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .frame(width: abs(offset))
        .clipped()
        .accessibilityIdentifier(side == .leading ? "threads.swipe.leading" : "threads.swipe.trailing")
    }

    private func handle(_ pan: UIPanGestureRecognizer) {
        switch pan.state {
        case .began:
            feedback.prepare()
            start = rest
            if open?.id != id { open = nil }
        case .changed:
            var x = start + pan.translation(in: nil).x
            if !allowsRight() { x = min(0, x) }
            x = max(-width, min(width, x))
            drag = x
            let past = abs(x) >= ThreadSwipeMath.fullThreshold(width: width, reveal: reveal)
            if past, !passedFull { feedback.impactOccurred() }
            passedFull = past
        case .ended:
            let outcome = ThreadSwipeMath.outcome(offset: drag ?? rest, width: width, reveal: reveal)
            finish()
            switch outcome {
            case .swipedRight: open = nil; swipedRight()
            case .swipedLeft: open = nil; swipedLeft()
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
    func threadSwipe(id: String, open: Binding<ThreadSwipeOpen?>, allowsRight: @escaping () -> Bool,
                     bands: (leading: Color, trailing: Color),
                     leading: @escaping () -> some View, trailing: @escaping () -> some View,
                     swipedRight: @escaping () -> Void, swipedLeft: @escaping () -> Void) -> some View {
        modifier(ThreadRowSwipe(id: id, open: open, allowsRight: allowsRight, bands: bands,
                                leading: leading, trailing: trailing, swipedRight: swipedRight, swipedLeft: swipedLeft))
    }
}
