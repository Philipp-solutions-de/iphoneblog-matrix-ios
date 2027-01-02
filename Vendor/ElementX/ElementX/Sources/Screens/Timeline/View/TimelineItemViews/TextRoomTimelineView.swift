//
// Copyright 2025 Element Creations Ltd.
// Copyright 2022-2025 New Vector Ltd.
//
// SPDX-License-Identifier: AGPL-3.0-only OR LicenseRef-Element-Commercial.
// Please see LICENSE files in the repository root for full details.
//

import Foundation
import LinkPresentation // iphoneblog
import OrderedCollections
import SwiftUI

struct TextRoomTimelineView: View, TextBasedRoomTimelineViewProtocol {
    static let maxLinkPreviewsToRender = 2
    
    @Environment(\.timelineContext) private var context
    let timelineItem: TextRoomTimelineItem
    
    private let linkMetadata: OrderedDictionary<URL, LinkMetadataProviderItem>
    /// iphoneblog: previews fetched for this message only; a reused cell shows another (ios#520).
    @State private var fetchedLinkMetadata = ItemKeyed<[URL: LinkMetadataProviderItem]>([:])
    
    init(timelineItem: TextRoomTimelineItem, linkMetadata: OrderedDictionary<URL, LinkMetadataProviderItem> = [:]) {
        self.timelineItem = timelineItem
        self.linkMetadata = linkMetadata
    }
    
    var body: some View {
        TimelineStyler(timelineItem: timelineItem) {
            // iphoneblog: a post that is only a link is one line, picture, title and site (hub#252).
            if context?.viewState.linkPreviewsEnabled ?? false, let link = timelineItem.onlyLink {
                ChatLinkLine(link: link, metadata: metadata(for: link.url), messageID: timelineItem.id.eventID ?? timelineItem.id.uniqueID.value)
            } else {
                message
            }
        }
        .task(id: timelineItem.id) { await fetchLinkPreviews() }
    }
    
    private func metadata(for url: URL) -> LPLinkMetadata? {
        let fetched = fetchedLinkMetadata[AnyHashable(timelineItem.id)][url]
        return (fetched ?? linkMetadata[url])?.metadata ?? context?.viewState.linkMetadataProvider?.metadataItems[url]?.metadata
    }
    
    private var message: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let attributedString = timelineItem.content.formattedBody {
                FormattedBodyText(attributedString: attributedString,
                                  trailingReservedSize: timelineItem.trailingReservedSize,
                                  boostFontSize: timelineItem.shouldBoost)
            } else {
                FormattedBodyText(text: timelineItem.body,
                                  trailingReservedSize: timelineItem.trailingReservedSize,
                                  boostFontSize: timelineItem.shouldBoost)
            }
            
            if context?.viewState.linkPreviewsEnabled ?? false, !linkMetadata.keys.isEmpty {
                VStack(spacing: 8) {
                    ForEach(linkMetadata.keys, id: \.absoluteString) { url in
                        let metadata = metadata(for: url)
                        LinkPreviewView(url: url, metadata: metadata)
                            .opensLinkPreview(url, metadata: metadata) // iphoneblog: the app's link rules (hub#190)
                    }
                }
                // Link previews report the full proposed width, which would otherwise stretch the bubble across the timeline.
                .frame(maxWidth: TimelineMediaFrame.maxLinkPreviewWidth)
                .padding(.bottom, 16)
            }
        }
    }
    
    private func fetchLinkPreviews() async {
        guard context?.viewState.linkPreviewsEnabled ?? false else {
            return
        }
        
        // Fetch the previews concurrently. The work stays on the main actor (the provider and
        // its LPLinkMetadata are main actor bound) but each network fetch suspends, so they still
        // overlap rather than running one after another.
        await withTaskGroup { taskGroup in
            // iphoneblog: a post that is only a link asks for its line's address (hub#252).
            for url in timelineItem.onlyLink.map({ [$0.url] }) ?? Array(timelineItem.links.prefix(Self.maxLinkPreviewsToRender)) {
                taskGroup.addTask {
                    await fetchLinkPreview(for: url)
                }
            }
        }
    }
    
    @MainActor
    private func fetchLinkPreview(for url: URL) async {
        let id = AnyHashable(timelineItem.id)
        if case let .success(metadata) = await context?.viewState.linkMetadataProvider?.fetchMetadataFor(url: url), !Task.isCancelled {
            fetchedLinkMetadata[id][url] = metadata
        }
    }
}
