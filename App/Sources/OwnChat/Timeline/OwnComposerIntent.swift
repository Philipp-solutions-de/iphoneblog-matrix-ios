import Foundation

/// What the timeline asks of the composer: answer a message ("Antworten") or change one of
/// one's own ("Bearbeiten"). `OwnTimeline.composerIntent` holds it; the composer shows it above
/// the field, fills the field for an edit, and sends with `OwnTimeline.submit(text:)`.
struct OwnComposerIntent: Identifiable, Equatable {
    enum Kind: Equatable { case reply, edit }

    /// New for every request, so asking twice for the same message still counts.
    let id: UUID
    let kind: Kind
    /// The message answered or edited.
    let eventID: String
    /// Who wrote it: "Antwort an <Name>".
    let senderName: String
    /// One line of it.
    let preview: String
    /// For an edit: the message's text, to put in the field. Empty for a reply.
    let text: String

    init(kind: Kind, message: OwnMessage) {
        id = UUID()
        self.kind = kind
        eventID = message.eventID ?? ""
        senderName = message.senderName ?? message.senderID
        preview = message.content.preview
        if kind == .edit, case .text(let text, _) = message.content { self.text = text.plain } else { text = "" }
    }

    /// "Antwort an Anna K." or "Nachricht bearbeiten".
    var title: String {
        kind == .reply ? "Antwort an \(senderName)" : "Nachricht bearbeiten"
    }
}
