import SwiftUI

/// A file or a voice message: its icon, name and size in a box. A tap downloads it and opens
/// the preview (two-media's FilePreview, QuickLook). A caption sits under it.
struct OwnFileRow: View {
    let file: OwnFile
    let open: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: open) {
                HStack(spacing: 10) {
                    Image(systemName: file.isAudio ? "waveform" : "doc")
                        .font(.system(size: 20))
                        .foregroundStyle(Theme.teal)
                        .frame(width: 36, height: 36)
                        .background(Theme.tealSoft, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(file.filename)
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(Theme.ink)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        if let size = file.size {
                            Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                .font(Theme.Font.time)
                                .foregroundStyle(Theme.ink3)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(10)
                .frame(maxWidth: 300, alignment: .leading)
                .background(Theme.surface, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.line, lineWidth: 1))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(file.isAudio ? "Audio" : "Datei"): \(file.filename)")
            .accessibilityIdentifier("two.message.file")
            if let caption = file.caption {
                OwnTextRow(text: caption, style: .normal, senderName: "")
            }
        }
    }
}
