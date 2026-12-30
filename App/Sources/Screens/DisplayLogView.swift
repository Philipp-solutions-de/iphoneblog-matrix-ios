import IBChatKit
import SwiftUI

/// "Protokoll teilen" under Ich › Über die App (hub#251): what the app wrote down when a room showed no
/// messages, whole, before anybody sends it. It goes out only through the share sheet, by the reader.
struct DisplayLogView: View {
    @ObservedObject private var log = ChatDisplayLog.shared

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                Text("Zeigt ein Raum keine Nachrichten, schreibt die App hier auf, wie die Liste gerade stand. Texte, Namen und Räume stehen nicht darin. Verschickt wird das Protokoll nur, wenn du es teilst.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.ink)
                if log.lines.isEmpty {
                    Text("Noch nichts aufgeschrieben.")
                        .font(Theme.Font.body)
                        .foregroundStyle(Theme.ink2)
                        .accessibilityIdentifier("log.empty")
                } else {
                    Text(log.text)
                        .font(.footnote.monospaced())
                        .foregroundStyle(Theme.ink2)
                        .textSelection(.enabled)
                        .accessibilityIdentifier("log.text")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Theme.Space.page)
            .padding(.vertical, 12)
        }
        .background(Theme.group)
        .navigationTitle("Protokoll")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if !log.lines.isEmpty {
                ToolbarItem(placement: .confirmationAction) {
                    ShareLink("Teilen", item: log.text).accessibilityIdentifier("log.share")
                }
            }
        }
    }
}
