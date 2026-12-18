#if DEBUG
import SwiftUI

/// ios#460: the #one hub's tiles with a fixed mix of states, for the design page that compares
/// today's look with the designs A, B and C. Debug builds only; rendered by OneMarksGalleryTests.
struct OneMarksGallery: View {
    let marks: OneRooms.Marks

    /// Read, new without a mention, mentioned once, mentioned several times, Threads with new
    /// replies. Room names as on the live server; the counts are made up.
    static let items: [OneRooms.Item] = [
        .init(id: "videos", name: "Alle Videos und Wochenrückblicke", threads: true, wide: true,
              badge: 0, mentions: 0, accessibilityID: "", open: {}),
        .init(id: "threads", name: "Threads", threads: true, wide: true,
              badge: 3, mentions: 0, accessibilityID: "", open: {}),
        .init(id: "allgemein", name: "allgemein", threads: false, badge: 0, mentions: 0, accessibilityID: "", open: {}),
        .init(id: "software", name: "software", threads: false, badge: 12, mentions: 0, accessibilityID: "", open: {}),
        .init(id: "entertainment", name: "entertainment", threads: false, badge: 4, mentions: 1, accessibilityID: "", open: {}),
        .init(id: "market", name: "market", threads: false, badge: 9, mentions: 3, accessibilityID: "", open: {}),
        .init(id: "bugs", name: "bugs", threads: false, badge: 0, mentions: 0, accessibilityID: "", open: {}),
        .init(id: "releases", name: "releases", threads: false, badge: 2, mentions: 0, accessibilityID: "", open: {}),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("#one")
                .font(marks == .c3 ? Theme.Font.oneTitle : Theme.Font.tabTitle)
                .foregroundStyle(marks.titleColor)
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, 14)
                .padding(.bottom, 10)
            OneRooms(items: Self.items, marks: marks)
                .padding(.top, 8)
        }
        .padding(.bottom, 24)
        .frame(width: 402, alignment: .topLeading)
        .background(Theme.background)
    }
}

#Preview("Heute") { OneMarksGallery(marks: .today) }
#Preview("A") { OneMarksGallery(marks: .dim) }
#Preview("B") { OneMarksGallery(marks: .border) }
#Preview("C") { OneMarksGallery(marks: .dot) }
#Preview("C2") { OneMarksGallery(marks: .dotRed) }
#endif
