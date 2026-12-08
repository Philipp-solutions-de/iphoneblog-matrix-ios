import SwiftUI

/// "Slack-Archiv" below the #one rooms: the imported archive rooms as one list, in the archive
/// space's order (SlackArchive). Grey and quiet: they are read only and never have news. A row
/// opens the room on its own, outside the #one room bar.
struct ArchiveRoomsSection: View {
    let rooms: [SlackArchive.Room]
    let open: (String) -> Void

    var body: some View {
        if !rooms.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                HubSection(SlackArchive.sectionTitle) {
                    Text("nur lesen")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.ink3)
                }
                VStack(spacing: 0) {
                    ForEach(Array(rooms.enumerated()), id: \.element.id) { index, room in
                        if index > 0 {
                            Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 50)
                        }
                        Button { open(room.id) } label: { row(room) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("archive.room.\(room.name)")
                    }
                }
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: Theme.Size.corner))
                .padding(.horizontal, Theme.Space.page)
            }
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("archive.section")
        }
    }

    private func row(_ room: SlackArchive.Room) -> some View {
        HStack(spacing: 12) {
            Image(systemName: "archivebox")
                .font(.system(size: 17))
                .foregroundStyle(Theme.ink3)
                .frame(width: 24)
                .accessibilityHidden(true)
            Text("#" + room.name)
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(Theme.ink2)
                .lineLimit(1)
            Spacer(minLength: 0)
            Image(systemName: "chevron.right")
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Theme.ink3)
                .accessibilityHidden(true)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("#\(room.name), \(SlackArchive.sectionTitle), nur lesen")
    }
}
