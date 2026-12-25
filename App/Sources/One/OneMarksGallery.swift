#if DEBUG
import IBChatKit
import SwiftUI

/// ios#460: the #one hub's tiles with a fixed mix of states, for the design page that compares
/// design C3. Debug builds only; rendered by OneMarksGalleryTests.
struct OneMarksGallery: View {
    /// Read, new without a mention, mentioned once, mentioned several times, Threads with new
    /// replies. Room names as on the live server; the counts are made up.
    static let items: [OneRooms.Item] = [
        .init(id: "videos", name: "Videos und Wochenrückblicke", threads: true, wide: true,
              accessibilityID: "", open: {}),
        .init(id: "threads", name: "Threads", threads: true, wide: true,
              mark: .dot, accessibilityID: "", open: {}),
        .init(id: "allgemein", name: "allgemein", threads: false, accessibilityID: "", open: {}),
        .init(id: "software", name: "software", threads: false, mark: .dot, accessibilityID: "", open: {}),
        .init(id: "entertainment", name: "entertainment", threads: false, mark: .mentions(1), accessibilityID: "", open: {}),
        .init(id: "market", name: "market", threads: false, mark: .mentions(3), accessibilityID: "", open: {}),
        .init(id: "bugs", name: "bugs", threads: false, accessibilityID: "", open: {}),
        .init(id: "releases", name: "releases", threads: false, mark: .dot, accessibilityID: "", open: {}),
    ]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("#one")
                .font(Theme.Font.oneTitle)
                .foregroundStyle(Theme.oneRed)
                .padding(.horizontal, Theme.Space.page)
                .padding(.top, 14)
                .padding(.bottom, 10)
            OneRooms(items: Self.items)
                .padding(.top, 8)
        }
        .padding(.bottom, 24)
        .frame(width: 402, alignment: .topLeading)
        .background(Theme.background)
    }
}

#Preview("C3") { OneMarksGallery() }
#endif
