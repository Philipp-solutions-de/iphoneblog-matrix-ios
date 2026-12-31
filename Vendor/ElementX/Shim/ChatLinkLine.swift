//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **A post that is only a link shows one line** (hub#252, "A, eine Zeile"): a small picture, the title on
// up to two lines, the site under it. It stands in the address's place, and the large preview is gone.
// Until the title is here, and where the page has none, the address stands in it.

import LinkPresentation
import SwiftUI

struct ChatLinkLine: View {
    let link: ChatOnlyLink
    let metadata: LPLinkMetadata?
    /// The message: a video opened in it stays open when its row scrolls away and comes back.
    let messageID: String

    @ObservedObject private var videos = ChatOpenVideos.shared
    @Environment(\.openURL) private var openURL
    @Environment(\.chatRowTapTaken) private var tapTaken
    @ScaledMetric(relativeTo: .callout) private var scaled: CGFloat = 40

    private var style: ChatKitStyle { ChatKitStyle.current }
    private var title: String? {
        if let metadata, ChatOnlyLink.isYouTubeVideo(link.url), let title = ChatVideoTitles.shared.title(link.url, metadata) { return title }
        return ChatOnlyLink.title(metadata?.title)
    }
    private var isVideo: Bool {
        LinkPreviewTap.keepsItsOwnTap(link.url, metadata: metadata)
            || (ChatOnlyLink.isYouTubeVideo(link.url) || Self.isTestVideo(link.url)) && ChatKitLinks.opensNothing?(link.url) != true
    }

    private static func isTestVideo(_ url: URL) -> Bool {
        #if DEBUG
        // UI tests: a page of this Mac's stands for a video; Apple's preview takes none for one.
        let page = ProcessInfo.processInfo.environment["IPHONEBLOG_VIDEO_PAGE"]
        return page != nil && (url.lastPathComponent == page || url.query() == page)
        #else
        return false
        #endif
    }

    var body: some View {
        if isVideo, videos.messages.contains(messageID) {
            opened
                .background { if videos.justOpened == messageID { ChatReveal { videos.justOpened = nil } } }
                .frame(maxWidth: TimelineMediaFrame.maxLinkPreviewWidth, alignment: .leading)
        } else {
            line
                .contentShape(Rectangle())
                .onTapGesture(perform: open)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel((isVideo ? ChatKitStrings.playVideo + ": " : "") + (title.map { "\($0), \(link.site)" } ?? link.text))
                .accessibilityHint(isVideo ? ChatKitStrings.playsVideo : "")
                .accessibilityAddTraits(isVideo ? .isButton : .isLink)
                .accessibilityAction(.default, open)
                .accessibilityIdentifier("row-link")
        }
    }

    private func open() {
        guard isVideo else { return openURL(link.url) }
        tapTaken()
        Task {
            // A finger on the list lets go of the reader's place (ChatPlace), and the tap comes before the list has
            // it back. Without it the messages above would move and not those below.
            try? await Task.sleep(for: .milliseconds(60))
            videos.open(messageID)
        }
    }

    /// The player where the line stood, and the words under it, which lead to the page.
    @ViewBuilder private var opened: some View {
        let isNew = videos.justOpened == messageID
        if let page = ChatVideoPlayer.page(link.url, startsPlaying: isNew) ?? (Self.isTestVideo(link.url) ? link.url : nil) {
            VStack(alignment: .leading, spacing: 6) {
                ChatVideoPlayer(page: page, link: link.url, startsPlaying: isNew)
                    .aspectRatio(16 / 9, contentMode: .fit)
                    .background(.black)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                words
                    .contentShape(Rectangle())
                    .onTapGesture { openURL(link.url) }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(title.map { "\($0), \(link.site)" } ?? link.text)
                    .accessibilityAddTraits(.isLink)
                    .accessibilityAction(.default) { openURL(link.url) }
            }
        } else {
            // Another site's video: Apple's card, with its own tap, as under a message with words.
            LinkPreviewView(url: link.url, metadata: metadata)
        }
    }

    private var line: some View {
        HStack(spacing: 10) {
            ChatLinkPicture(url: link.url, metadata: metadata, isVideo: isVideo)
                // Large text: the words need the width more.
                .frame(width: min(scaled, 56), height: min(scaled, 56))
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            ZStack(alignment: .leading) {
                // Always as tall as two lines and the site: nothing moves when the title comes.
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: "X").font(titleFont).lineLimit(2, reservesSpace: true)
                    Text(verbatim: "X").font(siteFont)
                }
                .hidden()
                words
            }
        }
        .frame(maxWidth: 480, alignment: .leading)
    }

    @ViewBuilder private var words: some View {
        if let title {
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: title).font(titleFont).foregroundStyle(style.colors.accent).lineLimit(2)
                // Cut at its front: the end says whose address it is.
                Text(verbatim: link.site).font(siteFont).foregroundStyle(style.colors.ink2).lineLimit(1).truncationMode(.head)
            }
        } else {
            Text(verbatim: link.text).font(.callout).foregroundStyle(style.colors.accent).lineLimit(2).truncationMode(.tail)
        }
    }

    private var titleFont: Font { .callout.weight(.semibold) }
    private var siteFont: Font { .footnote }
}

extension EnvironmentValues {
    /// For a tap in a message that is not the row's own: the row then does not open the thread (TimelineRowStyler).
    @Entry var chatRowTapTaken: () -> Void = { }
}

/// YouTube videos' titles, out of what Apple's preview has loaded anyway: nothing more is asked of anybody.
private final class ChatVideoTitles {
    static let shared = ChatVideoTitles()
    private var titles: [URL: String?] = [:]

    func title(_ url: URL, _ metadata: LPLinkMetadata) -> String? {
        if let known = titles[url] { return known }
        let title = Self.read(metadata)
        titles[url] = .some(title)
        return title
    }

    /// `LPLinkMetadata` has no property for the page's description, but keeps it when it is archived.
    private static func read(_ metadata: LPLinkMetadata) -> String? {
        guard let data = try? NSKeyedArchiver.archivedData(withRootObject: metadata, requiringSecureCoding: true),
              let archive = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              let objects = archive["$objects"] as? [Any] else { return nil }
        return objects.lazy.compactMap { ($0 as? String).flatMap(ChatOnlyLink.quotedTitle) }.first
    }
}

/// The videos opened from their line, until the app ends.
final class ChatOpenVideos: ObservableObject {
    static let shared = ChatOpenVideos()
    @Published private(set) var messages: Set<String> = []
    /// Opened by a tap a moment ago, not come back on screen.
    var justOpened: String?

    static func id(_ item: EventBasedTimelineItemProtocol) -> String { item.id.eventID ?? item.id.uniqueID.value }

    func open(_ message: String) {
        justOpened = message
        messages.insert(message)
    }
}

/// Shows all of what it stands behind, once that has opened.
private struct ChatReveal: UIViewRepresentable {
    let done: () -> Void

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.isUserInteractionEnabled = false
        Task { [weak view] in
            // The row takes a quarter of a second to open.
            try? await Task.sleep(for: .milliseconds(350))
            if let view { ChatJump.reveal(view) }
            done()
        }
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { }
}

/// The page's picture, else its icon, else a link sign.
private struct ChatLinkPicture: View {
    let url: URL
    let metadata: LPLinkMetadata?
    let isVideo: Bool
    /// Fetched for this address only: a reused row shows another one (ios#520).
    @State private var fetched = ItemKeyed<UIImage?>(nil)

    private static let kept = NSCache<NSURL, UIImage>()

    var body: some View {
        let picture = fetched[url] ?? Self.kept.object(forKey: url as NSURL)
        ZStack {
            ChatKitStyle.current.colors.surface
            if let picture {
                Color.clear.overlay { Image(uiImage: picture).resizable().scaledToFill() }.clipped()
            } else {
                Image(systemName: "link").font(.system(size: 16, weight: .semibold)).foregroundStyle(ChatKitStyle.current.colors.ink2)
            }
            if isVideo {
                Image(systemName: "play.fill").font(.system(size: 11)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(.black.opacity(0.72), in: Circle())
            }
        }
        .task(id: metadata.map(ObjectIdentifier.init)) { await fetch() }
    }

    private func fetch() async {
        guard let metadata, Self.kept.object(forKey: url as NSURL) == nil else { return }
        for provider in [metadata.imageProvider, metadata.iconProvider].compactMap(\.self) where provider.canLoadObject(ofClass: UIImage.self) {
            let picture: UIImage? = await withCheckedContinuation { done in
                _ = provider.loadObject(ofClass: UIImage.self) { picture, _ in done.resume(returning: picture as? UIImage) }
            }
            guard let picture, picture.size.width > 0, picture.size.height > 0 else { continue }
            // Small enough to keep, and still sharp where the line cuts it to a square.
            let scale = min(1, 168 / min(picture.size.width, picture.size.height))
            let small = await picture.byPreparingThumbnail(ofSize: CGSize(width: picture.size.width * scale, height: picture.size.height * scale)) ?? picture
            Self.kept.setObject(small, forKey: url as NSURL)
            if !Task.isCancelled { fetched[url] = small }
            return
        }
    }
}
