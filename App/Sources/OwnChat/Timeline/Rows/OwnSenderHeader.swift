import SwiftUI

/// The name and time over the first message of a sender's run; a bot's name in the bot teal
/// with a "Bot" pill (as in "one"). On the right a quiet + to react, as in "one" (testers found
/// reactions "mega versteckt" behind the long press, which stays).
struct OwnSenderHeader: View {
    let message: OwnMessage
    let openUser: (String) -> Void
    var react: (() -> Void)?
    @ObservedObject private var style = OwnChatStyle.shared

    var body: some View {
        let isBot = style.bots.contains(message.senderID)
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Button { openUser(message.senderID) } label: {
                Text(message.senderName ?? MentionsModel.localpart(message.senderID))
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
                    .accessibilityIdentifier("two.message.bot")
            }
            Text(message.date, format: .dateTime.hour().minute())
                .font(Theme.Font.time)
                .foregroundStyle(Theme.ink3)
            Spacer(minLength: 8)
            if let react {
                Button(action: react) {
                    Image(systemName: "face.smiling")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.ink3.opacity(0.7))
                        .frame(width: 32, height: 24, alignment: .trailing)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reagieren")
                .accessibilityIdentifier("two.message.react")
            }
        }
    }
}
