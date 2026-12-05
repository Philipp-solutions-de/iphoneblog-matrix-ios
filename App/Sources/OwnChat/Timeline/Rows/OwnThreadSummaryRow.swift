import SwiftUI

/// The card under a thread's first message, as in "one" (design C+): the thread's name or a grey
/// "Thread", then who answered last, the count in teal, when the last reply came, a dot while
/// replies are unread, a chevron. The whole card opens the thread. The server's count wins over
/// the timeline's once the threads store has it.
struct OwnThreadSummaryRow: View {
    let roomID: String
    let rootEventID: String
    let line: OwnThreadLine
    let open: () -> Void

    var body: some View {
        OwnThreadCard(line: line, store: OwnThreads.store, key: OwnThreadsStore.key(roomID, rootEventID), open: open)
    }
}

/// The card itself, watching the threads store when there is one.
private struct OwnThreadCard: View {
    let line: OwnThreadLine
    let store: OwnThreadsStore?
    let key: String
    let open: () -> Void

    var body: some View {
        if let store {
            Watching(store: store, line: line, key: key, open: open)
        } else {
            OwnThreadCardBody(line: line, name: nil, summary: nil, isUnread: false, open: open)
        }
    }

    private struct Watching: View {
        @ObservedObject var store: OwnThreadsStore
        let line: OwnThreadLine
        let key: String
        let open: () -> Void

        var body: some View {
            let summary = store.summaries[key]
            OwnThreadCardBody(line: line, name: store.names[key], summary: summary,
                              isUnread: summary.flatMap(\.lastReply).map { store.seen.isUnread(key: key, lastActivity: $0) } ?? false,
                              open: open)
        }
    }
}

struct OwnThreadCardBody: View {
    let line: OwnThreadLine
    let name: String?
    let summary: OwnThreadSummary?
    let isUnread: Bool
    let open: () -> Void

    /// The server's count once fetched; the timeline's until then.
    var count: Int { max(summary?.serverReplies ?? 0, summary?.replies ?? 0, line.replies) }
    private var last: Date? { summary?.lastReply ?? line.lastDate }

    var body: some View {
        Button(action: open) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.ink3)
                    Text(name ?? "Thread")
                        .font(.system(size: 15, weight: name == nil ? .semibold : .regular))
                        .foregroundStyle(name == nil ? Theme.ink3 : Theme.ink)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }
                HStack(spacing: 8) {
                    if let sender = line.lastSenderID {
                        MemberAvatar(userID: sender, name: line.lastSenderName ?? sender, size: 20)
                    }
                    Text(Self.replies(count))
                        .font(.system(size: 14, weight: isUnread ? .bold : .semibold))
                        .foregroundStyle(Theme.teal)
                        .lineLimit(1)
                        .layoutPriority(1)
                    if isUnread { Circle().fill(Theme.teal).frame(width: 7, height: 7) }
                    if let last {
                        Text(Self.lastReply(last))
                            .font(.system(size: 13, weight: isUnread ? .semibold : .regular))
                            .foregroundStyle(Theme.ink3)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.ink3)
                }
            }
            .padding(.vertical, 9)
            .padding(.horizontal, 11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Theme.surface))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .padding(.top, 2)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel([name.map { "\($0), Thread" } ?? "Thread", Self.replies(count), isUnread ? "ungelesen" : nil]
            .compactMap { $0 }.joined(separator: ", "))
        .accessibilityAddTraits(.isButton)
        .accessibilityIdentifier("two.message.thread")
    }

    static func replies(_ count: Int) -> String { count == 1 ? "1 Antwort" : "\(count) Antworten" }

    /// "Letzte Antwort vor 5 Min." style, from the system's relative wording in German.
    static func lastReply(_ date: Date, now: Date = .now) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "de_DE")
        formatter.unitsStyle = .short
        return "Letzte Antwort " + formatter.localizedString(for: date, relativeTo: now)
    }
}
