// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
// Picking attachments for #two: photos and videos (several at once), files, and the camera,
// from one menu. Everything picked arrives as `PickedAttachment`s, copied into the app's
// temporary folder, ready for `MediaPreparer`.

import AVFoundation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// One thing the person picked, before it is prepared for sending.
enum PickedAttachment: Identifiable {
    /// A photo's bytes as Photos hands them over, with their type (HEIC, JPEG, PNG, GIF…).
    case photo(data: Data, type: UTType)
    /// A video file in the temporary folder.
    case video(URL)
    /// Any other file in the temporary folder.
    case file(URL)

    var id: String {
        switch self {
        case .photo(let data, let type): "photo-\(type.identifier)-\(data.count)-\(data.hashValue)"
        case .video(let url), .file(let url): url.path
        }
    }
}

/// The + menu's attachment entries, with the pickers they open.
/// `label` is what the menu looks like (the composer's + button).
struct AttachmentPicker<Label: View>: View {
    /// How many photos and videos one pick may hold.
    var maxSelection = 10
    /// Extra entries at the end of the menu (the GIF library in #one rooms, for example).
    var extraItems: AnyView? = nil
    let onPick: ([PickedAttachment]) -> Void
    @ViewBuilder let label: () -> Label

    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var showsCamera = false

    var body: some View {
        Menu {
            if CameraPicker.isAvailable {
                Button { showsCamera = true } label: { SwiftUI.Label(AttachmentPickerText.camera, systemImage: "camera") }
            }
            Button { showsPhotos = true } label: { SwiftUI.Label(AttachmentPickerText.photos, systemImage: "photo.on.rectangle") }
            Button { showsFiles = true } label: { SwiftUI.Label(AttachmentPickerText.files, systemImage: "paperclip") }
            if let extraItems { extraItems }
        } label: {
            label()
        }
        .modifier(AttachmentPickers(maxSelection: maxSelection, showsPhotos: $showsPhotos, showsFiles: $showsFiles,
                                    showsCamera: $showsCamera, onPick: onPick))
    }
}

/// The menu's words, as in #one's + menu.
enum AttachmentPickerText {
    static let camera = "Kamera"
    static let photos = "Foto- und Videobibliothek"
    static let files = "Anhang"
}

/// The three pickers as one modifier, for a composer that builds its own menu.
struct AttachmentPickers: ViewModifier {
    var maxSelection = 10
    @Binding var showsPhotos: Bool
    @Binding var showsFiles: Bool
    @Binding var showsCamera: Bool
    let onPick: ([PickedAttachment]) -> Void

    @State private var photoItems: [PhotosPickerItem] = []

    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $showsPhotos, selection: $photoItems, maxSelectionCount: maxSelection,
                          selectionBehavior: .ordered, matching: .any(of: [.images, .videos]), preferredItemEncoding: .current)
            .onChange(of: photoItems) { _, items in
                guard !items.isEmpty else { return }
                photoItems = []
                Task {
                    let picked = await AttachmentLoading.load(items)
                    if !picked.isEmpty { onPick(picked) }
                }
            }
            .fileImporter(isPresented: $showsFiles, allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
                guard case .success(let urls) = result else { return }
                let picked = urls.compactMap(AttachmentLoading.copyPicked)
                if !picked.isEmpty { onPick(picked) }
            }
            .fullScreenCover(isPresented: $showsCamera) {
                CameraPicker { picked in
                    showsCamera = false
                    if let picked { onPick([picked]) }
                }
                .ignoresSafeArea()
            }
    }
}

/// Turning picker results into attachments.
enum AttachmentLoading {
    /// A fresh folder in the temporary directory for one picked file.
    static func temporaryFolder() -> URL {
        let folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("OwnMediaPicked", isDirectory: true)
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    /// Photos' items in the order picked; one that fails to load is left out.
    static func load(_ items: [PhotosPickerItem]) async -> [PickedAttachment] {
        var picked: [PickedAttachment] = []
        for item in items {
            if item.supportedContentTypes.contains(where: { $0.conforms(to: .movie) }) {
                if let movie = try? await item.loadTransferable(type: PickedMovie.self) { picked.append(.video(movie.url)) }
            } else {
                let type = item.supportedContentTypes.first { $0.conforms(to: .image) } ?? .image
                if let data = try? await item.loadTransferable(type: Data.self) { picked.append(.photo(data: data, type: type)) }
            }
        }
        return picked
    }

    /// A file from the Files app, copied out of its security scope. Videos become `.video`.
    static func copyPicked(_ url: URL) -> PickedAttachment? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let target = temporaryFolder().appendingPathComponent(url.lastPathComponent)
        do {
            try FileManager.default.copyItem(at: url, to: target)
        } catch {
            return nil
        }
        let type = UTType(filenameExtension: url.pathExtension) ?? .data
        return type.conforms(to: .movie) ? .video(target) : .file(target)
    }
}

/// A video from Photos as a file, copied into the temporary folder before Photos removes it.
struct PickedMovie: Transferable {
    let url: URL

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(contentType: .movie) { movie in
            SentTransferredFile(movie.url)
        } importing: { received in
            let target = AttachmentLoading.temporaryFolder().appendingPathComponent(received.file.lastPathComponent)
            try FileManager.default.copyItem(at: received.file, to: target)
            return PickedMovie(url: target)
        }
    }
}

/// The camera, for a photo or a video. Not available in the simulator.
struct CameraPicker: UIViewControllerRepresentable {
    static var isAvailable: Bool { UIImagePickerController.isSourceTypeAvailable(.camera) }

    let onDone: (PickedAttachment?) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onDone: onDone) }

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.mediaTypes = [UTType.image.identifier, UTType.movie.identifier]
        picker.videoQuality = .typeHigh
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let onDone: (PickedAttachment?) -> Void

        init(onDone: @escaping (PickedAttachment?) -> Void) { self.onDone = onDone }

        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let movie = info[.mediaURL] as? URL {
                let target = AttachmentLoading.temporaryFolder().appendingPathComponent(movie.lastPathComponent)
                onDone((try? FileManager.default.copyItem(at: movie, to: target)).map { .video(target) })
            } else if let image = info[.originalImage] as? UIImage, let data = image.jpegData(compressionQuality: 0.9) {
                // The camera's UIImage carries no location; MediaPreparer resizes it like any photo.
                onDone(.photo(data: data, type: .jpeg))
            } else {
                onDone(nil)
            }
        }

        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { onDone(nil) }
    }
}

#endif
