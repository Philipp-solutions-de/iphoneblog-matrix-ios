import SwiftUI

/// The search over the blog and #one (ADR-0010), opened in place over any tab (Thorsten,
/// 2026-12-06: "nicht eine komplett neue View"). A tap on the magnifier grows a field leftwards
/// out of it, keyboard up; typing shows the hits in a panel right under the field, over the page.
/// The panel is as tall as its hits, up to about two thirds of the screen, then scrolls. The x
/// where the magnifier was, a tap beside the panel or VoiceOver's escape close it; a hit closes
/// it and opens where it lives (MainView). The query and its hits stay for the next time.
struct SiteSearchOverlay: View {
    @ObservedObject var model: SiteSearchModel
    /// The magnifier's frame in the window; zero puts the field top right.
    let anchor: CGRect
    let close: () -> Void
    let open: (SiteSearchHit) -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    /// The field is out (animated from the magnifier's width to the full width).
    @State private var expanded = false
    /// The hits' own height, so one or two hits make a small panel.
    @State private var listHeight: CGFloat = 0

    private static let barHeight: CGFloat = 36
    /// Design round: Liquid Glass and the system's materials instead of our own card
    /// (IPHONEBLOG_SEARCH_STYLE=glass, SiteSearchStyle).
    private let glass = SiteSearchStyle.current == .glass

    private var hasQuery: Bool { !model.query.trimmingCharacters(in: .whitespaces).isEmpty }
    private var motion: Animation? { reduceMotion ? nil : .spring(response: 0.32, dampingFraction: 0.86) }

    var body: some View {
        GeometryReader { geo in
            // This reader keeps out of the keyboard: its height ends where the keyboard begins.
            let origin = geo.frame(in: .global).origin
            let screen = geo.size.height + geo.safeAreaInsets.top + geo.safeAreaInsets.bottom
            let right = anchor == .zero ? geo.size.width - Theme.Space.page : anchor.maxX - origin.x
            let top = anchor == .zero ? 8 : anchor.midY - origin.y - Self.barHeight / 2
            let width = max(right - Theme.Space.page, Self.barHeight)
            // The hits take the page's full width, also where the magnifier sits further in
            // (Für dich, beside "Alle gelesen").
            let panelWidth = max(geo.size.width - 2 * Theme.Space.page, width)
            let panelTop = top + Self.barHeight + 8
            // About two thirds of the screen, and never under the keyboard.
            let maxPanel = max(min(screen * 2 / 3, geo.size.height - panelTop - 12), 120)

            ZStack(alignment: .topLeading) {
                // The page stays behind, dimmed a little (glass: blurred); a tap on it closes the search.
                Group {
                    if glass {
                        Rectangle().fill(.ultraThinMaterial).opacity(expanded ? 1 : 0)
                    } else {
                        Color.black.opacity(expanded ? (colorScheme == .dark ? 0.45 : 0.22) : 0)
                    }
                }
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                    .onTapGesture { dismiss() }
                    .accessibilityHidden(true)

                bar(width: width)
                    .frame(width: width, alignment: .trailing)
                    .offset(x: Theme.Space.page, y: top)
                if expanded && hasQuery {
                    panel(maxHeight: maxPanel)
                        .frame(width: panelWidth)
                        .offset(x: Theme.Space.page, y: panelTop)
                        .transition(reduceMotion ? .opacity : .opacity.combined(with: .move(edge: .top)))
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { dismiss() }
        .onAppear {
            if reduceMotion { expanded = true } else { withAnimation(motion) { expanded = true } }
            focused = true
        }
    }

    // MARK: The field

    /// The field and, where the magnifier was, an x; collapsed it is only the circle.
    private func bar(width: CGFloat) -> some View {
        HStack(spacing: 8) {
            if expanded {
                field
                    .transition(.opacity)
            }
            Button(action: dismiss) {
                Image(systemName: expanded ? "xmark" : "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.ink)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: Self.barHeight, height: Self.barHeight)
                    .modifier(SearchChrome(glass: glass, shape: Circle(), fill: Theme.surface))
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Suche schließen")
            .accessibilityIdentifier("site-search.done")
        }
        .frame(width: expanded ? width : Self.barHeight, height: Self.barHeight, alignment: .trailing)
    }

    private var field: some View {
        HStack(spacing: 6) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(Theme.ink3)
                .accessibilityHidden(true)
            TextField(model.signedIn ? "Blog und #one durchsuchen" : "Blog durchsuchen", text: $model.query)
                .font(.system(size: 16))
                .foregroundStyle(Theme.ink)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit { focused = false }
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .accessibilityIdentifier("site-search.field")
            if !model.query.isEmpty {
                Button { model.query = ""; focused = true } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.ink3)
                        .frame(width: 28, height: Self.barHeight)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Suchtext löschen")
                .accessibilityIdentifier("site-search.clear")
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, model.query.isEmpty ? 12 : 4)
        .frame(maxWidth: .infinity, minHeight: Self.barHeight, maxHeight: Self.barHeight)
        .modifier(SearchChrome(glass: glass, shape: Capsule(), fill: Theme.surface))
        .overlay { if !glass { Capsule().strokeBorder(Theme.line, lineWidth: 1 / 3) } }
    }

    // MARK: The hits

    private func panel(maxHeight: CGFloat) -> some View {
        VStack(spacing: 0) {
            SiteSearchChips(filter: $model.filter, counts: model.counts, inset: 12, onGlass: glass)
            if model.hits.isEmpty {
                SiteSearchStatus(model: model)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 20)
                    .padding(.horizontal, 16)
            } else {
                // The chips' height (about 49 pt) comes off the room the hits may take.
                list
                    .frame(height: min(max(listHeight, 1), maxHeight - 49))
            }
        }
        .modifier(SearchPanelChrome(glass: glass, dark: colorScheme == .dark))
    }

    private var list: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                ForEach(model.hits) { hit in
                    SiteSearchHitCell(hit: hit, open: open)
                        .onAppear { if hit.id == model.hits.last?.id { model.loadMore() } }
                    if hit.id != model.hits.last?.id {
                        Rectangle().fill(Theme.line).frame(height: 1 / 3).padding(.leading, 16)
                    }
                }
                if model.loadingMore {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 12)
                }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { listHeight = $0 }
        }
        // A new word or filter starts its list at the top, not where the last one was scrolled
        // to, and measures afresh: a lazy stack that went from 60 hits to 2 kept part of the old
        // height, an empty strip under the two.
        .id("\(model.filter.rawValue)|\(model.query.trimmingCharacters(in: .whitespaces))")
        .scrollDismissesKeyboard(.immediately)
        .scrollBounceBehavior(.basedOnSize)
        .accessibilityIdentifier("site-search.list")
    }

    // MARK: Closing

    /// The field folds back into the magnifier, then the overlay goes.
    private func dismiss() {
        focused = false
        guard let motion else { close(); return }
        withAnimation(motion) { expanded = false } completion: { close() }
    }
}

/// One hit with, for a post merged with its video and discussion, a line for each.
struct SiteSearchHitCell: View {
    let hit: SiteSearchHit
    let open: (SiteSearchHit) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button { open(hit) } label: { SiteSearchRow(hit: hit) }
                .buttonStyle(.plain)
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

/// Alle · Beiträge · Videos · Links · Chat, each with its count from the server.
struct SiteSearchChips: View {
    @Binding var filter: SiteSearchFilter
    let counts: [String: Int]
    var inset: CGFloat = Theme.Space.page
    /// On Liquid Glass: no background of their own, the chips on the system's fill.
    var onGlass = false

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(SiteSearchFilter.allCases) { chip($0) }
            }
            .padding(.horizontal, inset)
            .padding(.vertical, 8)
        }
        .background(onGlass ? Color.clear : Theme.background)
        .overlay(alignment: .bottom) { if !onGlass { Rectangle().fill(Theme.line).frame(height: 1 / 3) } }
    }

    private func chip(_ option: SiteSearchFilter) -> some View {
        let selected = option == filter
        let count = option.count(in: counts)
        return Button { filter = option } label: {
            HStack(spacing: 5) {
                Text(option.title).font(.system(size: 14, weight: .semibold))
                if !counts.isEmpty {
                    Text(count > 99 ? "99+" : String(count))
                        .font(.system(size: 12, weight: .medium).monospacedDigit())
                        .opacity(0.75)
                }
            }
            .foregroundStyle(selected ? .white : Theme.ink2)
            .padding(.horizontal, 12)
            .frame(minHeight: 32)
            .background(selected ? AnyShapeStyle(Theme.teal) : (onGlass ? AnyShapeStyle(.fill.tertiary) : AnyShapeStyle(Theme.surface)), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(counts.isEmpty ? option.title : "\(option.title), \(count)")
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("site-search.filter.\(option.rawValue)")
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
        .buttonStyle(.plain)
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
            }
            if !hit.snippet.characters.isEmpty {
                Text(hit.snippet)
                    .font(.system(size: 15.5))
                    .foregroundStyle(Theme.ink2)
                    .lineLimit(3)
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
            Image(systemName: icon).font(.system(size: 10, weight: .bold))
            Text(label).font(Theme.Font.badge)
        }
        .foregroundStyle(kind == .one ? Theme.coralText : (kind == .link ? Theme.ink2 : Theme.teal))
        .padding(.horizontal, 7)
        .padding(.vertical, 3)
        .background(kind == .one ? Theme.coralSoft : (kind == .link ? Theme.surface : Theme.tealSoft), in: Capsule())
        .accessibilityLabel(label)
    }

    private var icon: String {
        switch kind {
        case .post: return "doc.text"
        case .one: return "number"
        case .video: return "play.fill"
        case .link: return "link"
        case .chat: return "bubble.left.and.bubble.right"
        case .discussion: return "text.bubble"
        }
    }
}
