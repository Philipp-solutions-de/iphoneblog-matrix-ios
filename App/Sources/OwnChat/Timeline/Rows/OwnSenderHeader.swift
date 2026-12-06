// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// The name and time over the first message of a sender's run; a bot's name in the bot teal
/// with a "Bot" pill (as in "one").
struct OwnSenderHeader: View {
    let message: OwnMessage
    let openUser: (String) -> Void
    @ObservedObject private var style = OwnChatStyle.shared

    var body: some View {
        let isBot = style.bots.contains(message.senderID)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { openUser(message.senderID) } label: {
                Text(message.content == .deletedAccount ? DeletedAccounts.anonName
                     : DeletedAccounts.shownName(message.senderID, given: message.senderName, deleted: style.deleted))
                    .font(Theme.Font.name)
                    .foregroundStyle(isBot ? Theme.bot : Theme.ink)
                    .lineLimit(1)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("two.message.sender")
            if isBot {
                Label("Bot", systemImage: "cpu")
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.bot)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .overlay(Capsule().stroke(Theme.bot, lineWidth: 1))
            }
            Text(message.date, format: .dateTime.hour().minute())
                .font(Theme.Font.time)
                .foregroundStyle(Theme.ink3)
        }
    }
}

#endif
