//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//

import SwiftUI

/// **The mark for something new**, the same on every surface (ios#460 design C3, ios#551): the red
/// dot, or the red pill with its number; nothing without news. White with red on a
/// teal ground. What is new is the rule's answer (ChatNews), never counted here.
public struct NewsMark: View {
    let mark: ChatNews.Mark
    let font: CGFloat
    let dot: CGFloat
    let onTeal: Bool
    private var red: Color { ChatKitStyle.current.colors.news }

    public init(mark: ChatNews.Mark, font: CGFloat = 13, dot: CGFloat = 11, onTeal: Bool = false) {
        self.mark = mark
        self.font = font
        self.dot = dot
        self.onTeal = onTeal
    }

    /// The most a pill says.
    public static func count(_ number: Int) -> String { number > 99 ? "99+" : "\(number)" }

    /// "software, neu", "software, 2 Erwähnungen", "software, 2 neue Beiträge" (C52).
    public static func spoken(_ name: String, _ mark: ChatNews.Mark) -> String {
        ([name, mark.spoken] as [String?]).compactMap(\.self).joined(separator: ", ")
    }

    public var body: some View {
        switch mark {
        case .none: EmptyView()
        case .dot: Circle().fill(onTeal ? Color.white : red).frame(width: dot, height: dot)
        case .mentions(let number, _):
            Text(Self.count(number))
                .font(.system(size: font, weight: .bold).monospacedDigit())
                .foregroundStyle(onTeal ? red : .white)
                .padding(.horizontal, font > 12 ? 7 : 6)
                .frame(minWidth: font + 9, minHeight: font + 9)
                .background(onTeal ? Color.white : red, in: Capsule())
        }
    }
}
