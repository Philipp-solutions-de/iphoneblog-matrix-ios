// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// The full-screen picture viewer for #two: pinch and double-tap zoom, pan, swipe down to
// close, share and save, with the sender and time on top.
// Present it with `.fullScreenCover(item:)` and `.mediaViewerBackground()` inside, or use
// `View.mediaViewer(item:loader:)`.

import MatrixRustSDK
import Photos
import SwiftUI
import UIKit

/// What the viewer shows: one picture and who sent it when.
struct MediaViewerItem: Identifiable {
    var id: String { source.url() }
    let source: MediaSource
    var thumbnail: MediaSource?
    var filename: String = "Bild.jpg"
    var mimeType: String?
    var senderName: String
    var date: Date
    var isAnimated = false
}

extension View {
    /// Shows the viewer full screen while `item` is set.
    func mediaViewer(item: Binding<MediaViewerItem?>, loader: MediaLoader) -> some View {
        fullScreenCover(item: item) { shown in
            MediaViewer(loader: loader, item: shown) { item.wrappedValue = nil }
                .presentationBackground(.clear)
        }
    }
}

struct MediaViewer: View {
    let loader: MediaLoader
    let item: MediaViewerItem
    let onClose: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var image: UIImage?
    @State private var failed = false
    @State private var zoomed = false
    @State private var drag: CGSize = .zero
    @State private var chromeHidden = false
    @State private var shareURL: URL?
    @State private var notice: String?

    /// How far down a drag must go to close.
    private static let closeDistance: CGFloat = 120

    private var dragFraction: CGFloat { min(1, abs(drag.height) / 300) }

    var body: some View {
        ZStack {
            Color.black.opacity(1 - dragFraction * 0.8).ignoresSafeArea()
            content
                .offset(y: drag.height)
                .scaleEffect(1 - dragFraction * 0.15)
            if !chromeHidden {
                chrome.transition(.opacity)
            }
            if let notice {
                Text(notice)
                    .font(Theme.Font.footnote)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.black.opacity(0.7), in: Capsule())
                    .transition(.opacity)
            }
        }
        .gesture(closeGesture, including: zoomed ? .subviews : .all)
        .statusBarHidden(chromeHidden)
        .task { await load() }
        .sheet(item: Binding(get: { shareURL.map(ShareFile.init) }, set: { shareURL = $0?.url })) { file in
            ActivityView(items: [file.url])
                .presentationDetents([.medium, .large])
        }
    }

    @ViewBuilder private var content: some View {
        if let image {
            ZoomableImage(image: reduceMotion ? (image.images?.first ?? image) : image, zoomed: $zoomed) {
                withAnimation(.easeInOut(duration: 0.2)) { chromeHidden.toggle() }
            }
            .ignoresSafeArea()
            .accessibilityLabel(item.isAnimated ? "GIF" : "Bild")
        } else if failed {
            VStack(spacing: 10) {
                Image(systemName: "exclamationmark.triangle").font(.system(size: 30))
                Text("Das Bild konnte nicht geladen werden.").font(Theme.Font.body)
            }
            .foregroundStyle(.white.opacity(0.8))
        } else {
            ProgressView().tint(.white)
        }
    }

    private var chrome: some View {
        VStack {
            HStack(alignment: .top, spacing: 12) {
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Schließen")
                VStack(alignment: .leading, spacing: 2) {
                    Text(item.senderName).font(Theme.Font.name).lineLimit(1)
                    Text(item.date.formatted(date: .abbreviated, time: .shortened))
                        .font(Theme.Font.time)
                        .foregroundStyle(.white.opacity(0.75))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.top, 4)
                Menu {
                    Button { Task { await share() } } label: { Label("Teilen", systemImage: "square.and.arrow.up") }
                    Button { Task { await save() } } label: { Label("Sichern", systemImage: "square.and.arrow.down") }
                } label: {
                    Image(systemName: "ellipsis")
                        .font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                }
                .accessibilityLabel("Mehr")
                .disabled(image == nil)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 8)
            .background(LinearGradient(colors: [.black.opacity(0.6), .clear], startPoint: .top, endPoint: .bottom).ignoresSafeArea())
            Spacer()
        }
        .opacity(1 - dragFraction)
    }

    private var closeGesture: some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                guard !zoomed, value.translation.height > 0 || drag != .zero else { return }
                drag = CGSize(width: 0, height: value.translation.height)
            }
            .onEnded { value in
                guard !zoomed else { return }
                if value.translation.height > Self.closeDistance || value.predictedEndTranslation.height > Self.closeDistance * 2 {
                    onClose()
                } else {
                    withAnimation(.spring(duration: 0.25)) { drag = .zero }
                }
            }
    }

    private func load() async {
        // The row's decoded thumbnail first, so the viewer never opens empty.
        if let thumbnail = item.thumbnail, let small = loader.cachedImage(for: thumbnail) {
            image = small
        } else if let small = loader.cachedImage(for: item.source) {
            image = small
        }
        do {
            image = try await loader.image(for: item.source, maxPixels: MediaLoader.viewerPixels, animate: item.isAnimated)
        } catch {
            if image == nil { failed = true }
        }
    }

    private func share() async {
        shareURL = try? await loader.file(for: item.source, filename: item.filename)
    }

    /// Saves the original to Photos ("add only": it needs NSPhotoLibraryAddUsageDescription,
    /// which the app has). A GIF goes in as its bytes, so it keeps moving.
    private func save() async {
        let status = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
        guard status == .authorized || status == .limited else {
            show("Kein Zugriff auf Fotos. Erlaube ihn in den Einstellungen.")
            return
        }
        do {
            let data = try await loader.data(for: item.source)
            try await PHPhotoLibrary.shared().performChanges {
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: data, options: nil)
            }
            show("In Fotos gesichert")
        } catch {
            show("Das Bild konnte nicht gesichert werden.")
        }
    }

    private func show(_ text: String) {
        withAnimation { notice = text }
        Task {
            try? await Task.sleep(for: .seconds(2))
            withAnimation { notice = nil }
        }
    }
}

private struct ShareFile: Identifiable {
    var id: String { url.path }
    let url: URL
}

/// The system share sheet.
struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

/// A picture in a scroll view: pinch to zoom, double-tap to zoom in at the tap or back out,
/// pan while zoomed. `zoomed` is true while it is larger than fitting, so the close swipe waits.
struct ZoomableImage: UIViewRepresentable {
    let image: UIImage
    @Binding var zoomed: Bool
    var onSingleTap: () -> Void = {}

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> CenteringScrollView {
        let scroll = CenteringScrollView()
        scroll.delegate = context.coordinator
        scroll.minimumZoomScale = 1
        scroll.maximumZoomScale = 5
        scroll.bouncesZoom = true
        scroll.showsVerticalScrollIndicator = false
        scroll.showsHorizontalScrollIndicator = false
        scroll.contentInsetAdjustmentBehavior = .never
        scroll.isScrollEnabled = false
        scroll.backgroundColor = .clear
        scroll.imageView.contentMode = .scaleAspectFit
        scroll.imageView.isUserInteractionEnabled = true

        let double = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.doubleTap(_:)))
        double.numberOfTapsRequired = 2
        scroll.addGestureRecognizer(double)
        let single = UITapGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.singleTap))
        single.require(toFail: double)
        scroll.addGestureRecognizer(single)
        scroll.accessibilityTraits = .image
        return scroll
    }

    func updateUIView(_ scroll: CenteringScrollView, context: Context) {
        context.coordinator.parent = self
        if scroll.imageView.image !== image {
            scroll.imageView.image = image
            scroll.setNeedsLayout()
        }
    }

    final class Coordinator: NSObject, UIScrollViewDelegate {
        var parent: ZoomableImage

        init(_ parent: ZoomableImage) { self.parent = parent }

        func viewForZooming(in scrollView: UIScrollView) -> UIView? { (scrollView as? CenteringScrollView)?.imageView }

        func scrollViewDidZoom(_ scrollView: UIScrollView) {
            let isZoomed = scrollView.zoomScale > 1.01
            // Panning only while zoomed: at fit size the drag belongs to the close swipe.
            scrollView.isScrollEnabled = isZoomed
            if parent.zoomed != isZoomed { parent.zoomed = isZoomed }
            scrollView.setNeedsLayout()
        }

        @objc func doubleTap(_ tap: UITapGestureRecognizer) {
            guard let scroll = tap.view as? CenteringScrollView else { return }
            if scroll.zoomScale > 1.01 {
                scroll.setZoomScale(1, animated: true)
            } else {
                let point = tap.location(in: scroll.imageView)
                let scale: CGFloat = 2.5
                let size = CGSize(width: scroll.bounds.width / scale, height: scroll.bounds.height / scale)
                scroll.zoom(to: CGRect(x: point.x - size.width / 2, y: point.y - size.height / 2,
                                       width: size.width, height: size.height), animated: true)
            }
        }

        @objc func singleTap() { parent.onSingleTap() }
    }
}

/// A scroll view that fits its image and keeps it centred while smaller than the screen.
final class CenteringScrollView: UIScrollView {
    let imageView = UIImageView()
    private var fittedFor: CGSize = .zero
    private var fittedImage: UIImage?

    override init(frame: CGRect) {
        super.init(frame: frame)
        addSubview(imageView)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard let image = imageView.image, bounds.width > 0, bounds.height > 0 else { return }
        if fittedFor != bounds.size || fittedImage !== image {
            // A new image or size: fit it at zoom 1.
            fittedFor = bounds.size
            fittedImage = image
            zoomScale = 1
            let fit = MediaSizing.fit(image.size, in: bounds.size)
            imageView.frame = CGRect(origin: .zero, size: fit)
            contentSize = fit
        }
        // Centre while smaller than the view.
        let offsetX = max(0, (bounds.width - contentSize.width) / 2)
        let offsetY = max(0, (bounds.height - contentSize.height) / 2)
        imageView.center = CGPoint(x: contentSize.width / 2 + offsetX, y: contentSize.height / 2 + offsetY)
    }
}

extension MediaSizing {
    /// `size` scaled to fit `box`, keeping its aspect ratio (up or down).
    static func fit(_ size: CGSize, in box: CGSize) -> CGSize {
        guard size.width > 0, size.height > 0 else { return box }
        let scale = min(box.width / size.width, box.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

#endif
