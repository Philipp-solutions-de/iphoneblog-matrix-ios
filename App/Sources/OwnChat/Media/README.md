# OwnChat/Media: pictures, GIFs, videos and files for #two

Our own code (no Element X, no ChatKit). Create one `MediaLoader` per session and pass it down.

| Type / function | What it does |
|---|---|
| `MediaLoader(client:diskDirectory:)` | Loads media via the SDK; NSCache of decoded images, bytes on disk in Caches/OwnMedia, shared in-flight requests. |
| `.data(for:)`, `.thumbnailData(for:size:)` | Original (decrypted) bytes / the server's thumbnail at `size` pixels. |
| `.image(for:thumbnail:maxPixels:animate:) async throws -> UIImage` | Decoded off the main thread, ≤ `maxPixels` (`rowPixels` 1024, `viewerPixels` 4096); GIFs animated. |
| `.cachedImage(for:thumbnail:maxPixels:animate:) -> UIImage?` | Memory cache only, synchronous. |
| `.file(for:filename:progress:) async throws -> URL` | A temp file for QuickLook/sharing; progress 0…1 for plain media. `.clear()` empties both caches. |
| `MediaSizing.displaySize(width:height:maxWidth:maxHeight:)`, `.fit(_:in:)`, `.thumbnailPixels(for:scale:)` | Row frame from the event's size (4:3 without one, ≥ 60 pt), fitting, thumbnail request size. |
| `OwnMediaImage(loader:source:thumbnail:pixelSize:maxWidth:maxHeight:cornerRadius:isAnimated:)` | A row's picture: reserves its frame, placeholder → thumbnail → full; GIF plays (first frame with Reduce Motion). |
| `MediaImageView(image:animate:contentMode:)` | UIImageView in SwiftUI, so animated UIImages play. |
| `MediaViewerItem(source:thumbnail:filename:mimeType:senderName:date:isAnimated:)` + `View.mediaViewer(item:loader:)` | Full-screen viewer: pinch/double-tap zoom, pan, swipe down closes, tap hides chrome, Teilen/Sichern (add-only Photos access). `MediaViewer(loader:item:onClose:)` to embed it yourself. |
| `FilePreviewItem(source:filename:size:)` + `View.filePreview(item:loader:)` | Downloads with a progress bar, then QuickLook (files and videos). `FilePreview(loader:item:onClose:)`, `QuickLookView(url:onClose:)`. |
| `AttachmentPicker(maxSelection:extraItems:onPick:label:)` | The + menu: Kamera (device only), Foto- und Videobibliothek (up to 10, ordered), Anhang (Files). `onPick([PickedAttachment])`. |
| `AttachmentPickers(maxSelection:showsPhotos:showsFiles:showsCamera:onPick:)` | The same pickers as a ViewModifier, for a composer with its own menu. |
| `PickedAttachment` | `.photo(data:type:)`, `.video(URL)`, `.file(URL)`; files are copies in the temp folder. |
| `UploadPreview(attachments:captionPlaceholder:onSend:onCancel:)` | Sheet: previews, caption field, Senden; prepares while open; `onSend([PreparedMedia], caption?)`. Caller dismisses. Present it with `.sheet(item:)` holding the pick, not `isPresented:` (that shows a stale, empty pick). |
| `MediaPreparer.prepare(_:date:) async throws -> PreparedMedia` | ≤ 2560 px, upright, no metadata (no GPS), HEIC→JPEG, PNG stays, GIF ≤ 8 MB stays; video → MP4 ≤ 1080p without metadata; 800 px JPEG thumbnail + blurhash. Also `prepareImage(data:type:date:)`, `prepareVideo(_:date:)`, `prepareFile(_:)`. |
| `PreparedMedia` | `kind` (.image/.video/.file), `fileURL`, `mimeType`, `size`, `width`, `height`, `duration`, `isAnimated`, `thumbnail`, `blurhash`. |
| `MediaSender()` (`@MainActor ObservableObject`) | `send(_ prepared:caption:on timeline:inThread:) async throws`; `state` (.idle/.sending(Double?)/.sent/.failed/.cancelled), `progress: AnyPublisher<Double?, Never>`, `cancel()`. One sender per attachment in flight. Cancelling the calling task does not stop the upload; only `cancel()` does. |
| `View.mediaPlayground(client:)` | Debug only (`#if DEBUG`; nothing in Release): the playground over the app when launched with `-IPHONEBLOG_MEDIA_PLAYGROUND`. Env `IPHONEBLOG_MEDIA_THREAD_ROOT` adds a send-into-thread button; `IPHONEBLOG_MEDIA_AUTOSEND=<photo path>` sends that photo to the room (and the thread) by itself, for scripted checks. |

Notes: progress needs `client.enableSendQueueUploadProgress(enable: true)` (ChatSession does it). `inThread:` is for a room's live timeline; on a thread's own timeline (`TimelineFocus.thread`) leave it nil. Caption goes with the first attachment only (as in the share extension).
