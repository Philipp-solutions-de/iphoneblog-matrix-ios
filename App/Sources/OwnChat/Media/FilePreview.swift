// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// QuickLook for a file or video from a #two message. The file comes down to a temporary file
// first, with a progress bar, then QuickLook shows it with its own share button.
// Present it with `.sheet(item:)` or `.fullScreenCover(item:)`, or `View.filePreview(item:loader:)`.

import MatrixRustSDK
import QuickLook
import SwiftUI

/// The file a preview shows.
struct FilePreviewItem: Identifiable {
    var id: String { source.url() }
    let source: MediaSource
    var filename: String
    /// The size in bytes from the event, for the text under the bar.
    var size: UInt64?
}

extension View {
    /// Shows the preview full screen while `item` is set.
    func filePreview(item: Binding<FilePreviewItem?>, loader: MediaLoader) -> some View {
        fullScreenCover(item: item) { shown in
            FilePreview(loader: loader, item: shown) { item.wrappedValue = nil }
        }
    }
}

struct FilePreview: View {
    let loader: MediaLoader
    let item: FilePreviewItem
    let onClose: () -> Void

    @State private var url: URL?
    @State private var fraction: Double?
    @State private var failed = false

    var body: some View {
        Group {
            if let url {
                QuickLookView(url: url, onClose: onClose).ignoresSafeArea()
            } else {
                NavigationStack {
                    VStack(spacing: 16) {
                        Image(systemName: failed ? "exclamationmark.triangle" : "doc")
                            .font(.system(size: 40))
                            .foregroundStyle(Theme.ink3)
                        Text(item.filename)
                            .font(Theme.Font.rowTitle)
                            .foregroundStyle(Theme.ink)
                            .multilineTextAlignment(.center)
                        if failed {
                            Text("Die Datei konnte nicht geladen werden.")
                                .font(Theme.Font.footnote)
                                .foregroundStyle(Theme.ink3)
                            Button("Erneut versuchen") { Task { await load() } }
                                .font(Theme.Font.button)
                                .tint(Theme.teal)
                        } else {
                            if let fraction {
                                ProgressView(value: fraction).tint(Theme.teal).frame(maxWidth: 240)
                            } else {
                                ProgressView().tint(Theme.ink3)
                            }
                            if let size = item.size {
                                Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                    .font(Theme.Font.footnote)
                                    .foregroundStyle(Theme.ink3)
                            }
                        }
                    }
                    .padding(Theme.Space.page)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Theme.background)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Abbrechen", action: onClose)
                        }
                    }
                }
            }
        }
        .task { await load() }
    }

    private func load() async {
        failed = false
        do {
            url = try await loader.file(for: item.source, filename: item.filename) { value in
                Task { @MainActor in fraction = value }
            }
        } catch {
            failed = true
        }
    }
}

/// QLPreviewController in a navigation controller, with a Fertig button that closes it.
struct QuickLookView: UIViewControllerRepresentable {
    let url: URL
    let onClose: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIViewController(context: Context) -> UINavigationController {
        let preview = QLPreviewController()
        preview.dataSource = context.coordinator
        preview.navigationItem.leftBarButtonItem = UIBarButtonItem(
            systemItem: .done, primaryAction: UIAction { _ in context.coordinator.parent.onClose() })
        return UINavigationController(rootViewController: preview)
    }

    func updateUIViewController(_ controller: UINavigationController, context: Context) {
        context.coordinator.parent = self
    }

    final class Coordinator: NSObject, QLPreviewControllerDataSource {
        var parent: QuickLookView

        init(_ parent: QuickLookView) { self.parent = parent }

        func numberOfPreviewItems(in controller: QLPreviewController) -> Int { 1 }

        func previewController(_ controller: QLPreviewController, previewItemAt index: Int) -> QLPreviewItem {
            parent.url as NSURL
        }
    }
}

#endif
