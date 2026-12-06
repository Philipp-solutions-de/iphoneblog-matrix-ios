// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// A deleted message: a quiet line where it was.
struct OwnDeletedRow: View {
    var body: some View {
        Label("Nachricht gelöscht", systemImage: "trash")
            .font(.system(size: 15).italic())
            .foregroundStyle(Theme.ink3)
            .accessibilityIdentifier("two.message.deleted")
    }
}

/// A message the bot erased with its account: "Account wurde gelöscht" where it was
/// (DeletedAccounts).
struct OwnDeletedAccountRow: View {
    var body: some View {
        Label(DeletedAccounts.placeholder, systemImage: "person.crop.circle.badge.xmark")
            .font(.system(size: 15).italic())
            .foregroundStyle(Theme.ink3)
            .accessibilityIdentifier("two.message.deletedAccount")
    }
}

/// A thread reply the bot erased, placed by its time (OwnTimelineLayout.merging): the letter
/// avatar, "Gelöschtes Konto", the time and "Account wurde gelöscht". Display only: no menu,
/// reactions or reply.
struct OwnTombstoneRow: View {
    let tombstone: DeletedAccounts.Tombstone

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            InitialsAvatar(name: DeletedAccounts.anonName, size: Theme.Size.chatAvatar)
            VStack(alignment: .leading, spacing: 4) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Text(DeletedAccounts.anonName).font(Theme.Font.name).foregroundStyle(Theme.ink3).lineLimit(1)
                    Text(tombstone.date, format: .dateTime.hour().minute())
                        .font(Theme.Font.time)
                        .foregroundStyle(Theme.ink3)
                }
                OwnDeletedAccountRow()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, Theme.Space.page - 4)
        .padding(.top, 14)
        .padding(.bottom, 2)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("two.message.tombstone")
    }
}
#endif
