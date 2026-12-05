import SwiftUI

/// The reactions under a message as chips: the key and its count, the reader's own outlined in
/// teal. A tap adds or takes back the reader's; a long press, or the + at the end, opens the
/// picker with every emoji.
struct OwnReactionChips: View {
    let reactions: [OwnReaction]
    let toggle: (String) -> Void
    let more: () -> Void

    var body: some View {
        OwnFlowLayout(spacing: 6) {
            ForEach(reactions) { reaction in
                Button { toggle(reaction.key) } label: {
                    HStack(spacing: 4) {
                        Text(reaction.key).font(.system(size: 15))
                        Text("\(reaction.count)").font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(reaction.isMine ? Theme.teal : Theme.ink2)
                    }
                    .padding(.horizontal, 8)
                    .frame(minHeight: 28)
                    .background(reaction.isMine ? Theme.tealSoft : Theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(reaction.isMine ? Theme.teal : Theme.line, lineWidth: 1))
                }
                .buttonStyle(.plain)
                .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in more() })
                .accessibilityLabel("\(reaction.key) \(reaction.count)")
                .accessibilityAddTraits(reaction.isMine ? .isSelected : [])
                .accessibilityIdentifier("two.reaction")
            }
            Button(action: more) {
                Image(systemName: "face.smiling")
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.ink3)
                    .padding(.horizontal, 8)
                    .frame(minHeight: 28)
                    .background(Theme.surface, in: Capsule())
                    .overlay(Capsule().stroke(Theme.line, lineWidth: 1))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Reaktion hinzufügen")
            .accessibilityIdentifier("two.reaction.add")
        }
        .padding(.top, 2)
    }
}

/// Lays its children out in lines, wrapping when a line is full.
struct OwnFlowLayout: Layout {
    var spacing: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, line: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += line + spacing; line = 0 }
            x += size.width + spacing
            line = max(line, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: widest, height: y + line)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, line: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX, x + size.width > bounds.maxX { x = bounds.minX; y += line + spacing; line = 0 }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            line = max(line, size.height)
        }
    }
}
