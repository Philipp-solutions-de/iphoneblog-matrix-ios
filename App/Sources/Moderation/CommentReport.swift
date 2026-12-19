import SwiftUI
import UIKit

/// **"Melden" on every comment** (ios#490, App Review 1.2): the rows drawn from the Blog's
/// public files (the end of an article, the comments list for readers without #one, a video's
/// comments box) had no way to report one. A #one member reports in the app, as in the
/// conversation views (the Blog room's report, ReportSheet); everyone else, signed out too,
/// writes to the moderation address with the comment named, as the chat's report does.
enum CommentReport {
    enum Action: Equatable {
        /// The app's report sheet for the comment in the Blog room.
        case sheet(roomID: String, eventID: String)
        /// A mail to the moderation address.
        case mail(URL)
    }

    /// What "Melden" does for a comment. Nil only when there is neither a room nor an address.
    static func action(eventID: String, article: URL?, isMember: Bool, blogRoomID: String?,
                       address: String? = Moderation.contactAddress) -> Action? {
        if isMember, let blogRoomID {
            return .sheet(roomID: blogRoomID, eventID: eventID)
        }
        return mailURL(eventID: eventID, article: article, address: address).map(Action.mail)
    }

    /// `mailto:` the moderation address, with the comment's ID and its article: what a moderator
    /// needs to find it, and nothing about the reader.
    static func mailURL(eventID: String, article: URL?, address: String? = Moderation.contactAddress) -> URL? {
        guard let address, !address.isEmpty else { return nil }
        var lines = ["Was stimmt an diesem Kommentar nicht?", "", "", "---", "Kommentar: \(eventID)"]
        if let article { lines.append("Artikel: \(article.absoluteString)") }
        var parts = URLComponents()
        parts.scheme = "mailto"
        parts.path = address
        parts.queryItems = [URLQueryItem(name: "subject", value: "Kommentar melden"),
                            URLQueryItem(name: "body", value: lines.joined(separator: "\n"))]
        // URLComponents leaves "+" and "&" in a value alone; a mail client reads "+" as itself,
        // but "&" would end the body.
        parts.percentEncodedQuery = parts.percentEncodedQuery?.replacingOccurrences(of: "+", with: "%2B")
        return parts.url
    }

    /// "Melden" for a comment row: the sheet through the router, or the mail.
    @MainActor static func perform(eventID: String, article: URL?, router: Router) {
        switch action(eventID: eventID, article: article, isMember: router.isMember, blogRoomID: router.blogRoomID) {
        case .sheet(let roomID, let eventID)?:
            router.moderation = .reportMessage(roomID: roomID, eventID: eventID)
        case .mail(let url)?:
            UIApplication.shared.open(url)
        case nil:
            break
        }
    }
}

/// The long-press menu of a comment drawn from the public files: "Melden".
struct CommentReportMenu: ViewModifier {
    let eventID: String
    let article: URL?
    let router: Router?

    func body(content: Content) -> some View {
        if let router {
            content.contextMenu {
                Button("Melden", systemImage: "flag") {
                    CommentReport.perform(eventID: eventID, article: article, router: router)
                }
                .accessibilityIdentifier("comment.report")
            }
        } else {
            content
        }
    }
}
