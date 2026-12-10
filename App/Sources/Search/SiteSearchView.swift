import SwiftUI

/// One hit with, for a post merged with its video and discussion, a line for each.
struct SiteSearchHitCell: View {
    let hit: SiteSearchHit
    let open: (SiteSearchHit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Borderless, not plain: in a List row with several buttons, plain ones all fire on one
            // tap, so an article hit opened its discussion line's target too (Thorsten,
            // 2026-12-06: the discussion instead of the article).
            Button { open(hit) } label: { SiteSearchRow(hit: hit) }
                .buttonStyle(.borderless)
            if let video = hit.videoHit {
                SiteSearchSubline(text: hit.videoLine, systemImage: "play.circle", id: "search.video") { open(video) }
            }
            if let discussion = hit.discussionHit {
                SiteSearchSubline(text: hit.discussionLine, systemImage: "bubble.left.and.bubble.right",
                                  id: "search.discussion") { open(discussion) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }
}

/// What the search says while it has no hits: small, not a page of its own.
struct SiteSearchStatus: View {
    @ObservedObject var model: SiteSearchModel

    var body: some View {
        switch model.state {
        case .searching, .idle:
            ProgressView().accessibilityIdentifier("site-search.loading")
        case .done:
            message("Keine Treffer", model.filter == .all ? "Versuch ein anderes Wort." : "Unter „Alle“ gibt es vielleicht mehr.")
        case .failed(.rate):
            message("Zu viele Suchen auf einmal", "Einen Moment warten, dann geht es weiter.")
        case .failed:
            message("Die Suche ist gerade nicht erreichbar", nil)
        }
    }

    private func message(_ title: String, _ detail: String?) -> some View {
        VStack(spacing: 4) {
            Text(title).font(.system(size: 16, weight: .semibold)).foregroundStyle(Theme.ink)
            if let detail {
                Text(detail).font(.system(size: 14)).foregroundStyle(Theme.ink2)
            }
        }
        .multilineTextAlignment(.center)
    }
}

/// One hit: the type badge, the title, the snippet with its marks, and who, where, when.
/// Everything it draws was prepared off the main thread (SiteSearchPage.prepare).
/// A small teal line under a merged post that opens its video or its discussion.
struct SiteSearchSubline: View {
    let text: String
    let systemImage: String
    let id: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(text, systemImage: systemImage)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.teal)
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .accessibilityIdentifier(id)
    }
}

struct SiteSearchRow: View {
    let hit: SiteSearchHit

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                SiteSearchBadge(kind: hit.kind, label: hit.label)
                if hit.locked {
                    Label("Nur für #one", systemImage: "lock.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.coralText)
                        .labelStyle(.titleAndIcon)
                }
            }
            if !hit.title.characters.isEmpty {
                Text(hit.title)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !hit.snippet.characters.isEmpty {
                Text(hit.snippet)
                    .font(.system(size: 15.5))
                    .foregroundStyle(Theme.ink2)
                    .lineLimit(3)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            if !hit.more.isEmpty {
                Text(hit.more)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.teal)
                    .lineLimit(1)
                    .accessibilityIdentifier("search.more")
            }
            if !hit.meta.isEmpty {
                Text(hit.meta)
                    .font(Theme.Font.time)
                    .foregroundStyle(Theme.ink3)
                    .lineLimit(1)
            }
        }
        // A button's label centres text of several lines; a hit reads from the left like the
        // heading and the date line (#312).
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("site-search-hit")
    }
}

/// The kind of content: coral for #one only (the colour rule in Theme.swift), teal for the rest.
struct SiteSearchBadge: View {
    let kind: SiteSearchHit.Kind
    let label: String

    var body: some View {
        HStack(spacing: 3) {
            if let icon = Self.icon(kind: kind, label: label) {
                Image(systemName: icon).font(.system(size: 10, weight: .bold))
            }
            Text(label).font(Theme.Font.badge)
        }
        .foregroundStyle(kind == .one ? Theme.coralText : (kind == .link ? Theme.ink2 : Theme.teal))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(kind == .one ? Theme.coralSoft : (kind == .link ? Theme.surface : Theme.tealSoft), in: Capsule())
        .accessibilityLabel(label)
    }

    /// The badge's symbol; none where the label starts with its own "#" ("#one"), so the badge
    /// shows one "#", not "# #one" (#312).
    static func icon(kind: SiteSearchHit.Kind, label: String) -> String? {
        if label.hasPrefix("#") { return nil }
        switch kind {
        case .post: return "doc.text"
        case .one: return "number"
        case .video: return "play.fill"
        case .link: return "link"
        case .chat, .archive: return "sofa"
        case .discussion: return "text.bubble"
        }
    }
}
