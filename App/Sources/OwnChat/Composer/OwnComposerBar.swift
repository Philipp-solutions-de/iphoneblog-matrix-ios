// The composer under a room's or a thread's timeline in tab "two", at parity with "one": the
// + menu (photos, files, camera, GIFs), the text field with "@" mentions, the send button, a
// quote bar while replying or editing, and a row per upload with its progress.

import MatrixRustSDK
import SwiftUI

struct OwnComposerBar: View {
    @ObservedObject var timeline: OwnTimeline
    let placeholder: String
    @StateObject private var model: OwnComposerModel
    @State private var fieldHeight: CGFloat = 38
    @State private var batch: ComposerBatch?
    @State private var showsPhotos = false
    @State private var showsFiles = false
    @State private var showsCamera = false

    init(timeline: OwnTimeline, host: ChatHost, placeholder: String) {
        self.timeline = timeline
        self.placeholder = placeholder
        _model = StateObject(wrappedValue: OwnComposerModel(target: timeline, host: host))
    }

    var body: some View {
        VStack(spacing: 0) {
            if !model.suggestions.isEmpty { suggestions }
            ForEach(model.uploads) { UploadRow(upload: $0, sender: $0.sender) { model.cancel($0) } }
            if let context = model.context { quoteBar(context) }
            HStack(alignment: .bottom, spacing: 8) {
                plusMenu
                ComposerTextView(model: model, placeholder: placeholder, height: $fieldHeight)
                    .frame(height: fieldHeight)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 20, style: .continuous).stroke(Theme.line, lineWidth: 1))
                sendButton
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .background(Theme.background)
        .overlay(alignment: .top) { Rectangle().fill(Theme.line).frame(height: 1) }
        .modifier(AttachmentPickers(showsPhotos: $showsPhotos, showsFiles: $showsFiles, showsCamera: $showsCamera) { picked in
            batch = ComposerBatch(items: picked)
        })
        .sheet(item: $batch) { batch in
            UploadPreview(attachments: batch.items, onSend: { prepared, caption in
                self.batch = nil
                model.send(prepared, caption: caption)
            }, onCancel: { self.batch = nil })
        }
        .task { await model.loadDraft() }
        .onChange(of: timeline.composerIntent?.id) { _, _ in
            if let intent = timeline.composerIntent { model.apply(intent) }
        }
        .onDisappear { Task { await model.saveDraft() } }
    }

    // MARK: Parts

    private var plusMenu: some View {
        Menu {
            if CameraPicker.isAvailable {
                Button { showsCamera = true } label: { Label(AttachmentPickerText.camera, systemImage: "camera") }
            }
            Button { showsPhotos = true } label: { Label(AttachmentPickerText.photos, systemImage: "photo.on.rectangle") }
            Button { showsFiles = true } label: { Label(AttachmentPickerText.files, systemImage: "paperclip") }
            if model.offersGIFs {
                Button { model.pickGIF() } label: { Label("GIFs aus dem Chat", systemImage: "face.smiling") }
            }
        } label: {
            Image(systemName: "plus")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.ink2)
                .frame(width: 38, height: 38)
                .background(Theme.surface, in: Circle())
                .overlay(Circle().stroke(Theme.line, lineWidth: 1))
        }
        .accessibilityLabel("Anhang hinzufügen")
        .accessibilityIdentifier("two.composer.plus")
    }

    private var sendButton: some View {
        Button(action: model.send) {
            Image(systemName: model.isEditing ? "checkmark.circle.fill" : "arrow.up.circle.fill")
                .font(.system(size: 34))
                .foregroundStyle(model.canSend ? Theme.teal : Theme.ink3)
        }
        .disabled(!model.canSend)
        .accessibilityLabel(model.isEditing ? "Änderung sichern" : "Senden")
        .accessibilityIdentifier("two.send")
    }

    private func quoteBar(_ context: ComposerContext) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Rectangle().fill(Theme.teal).frame(width: 3).clipShape(Capsule())
            VStack(alignment: .leading, spacing: 2) {
                Text(context.kind == .reply ? "Antwort an \(context.name)" : "Nachricht bearbeiten")
                    .font(Theme.Font.footnote.weight(.semibold))
                    .foregroundStyle(Theme.teal)
                Text(context.snippet.isEmpty ? "Anhang" : context.snippet)
                    .font(Theme.Font.footnote)
                    .foregroundStyle(Theme.ink2)
                    .lineLimit(2)
            }
            Spacer(minLength: 0)
            Button(action: model.cancelContext) {
                Image(systemName: "xmark.circle.fill").font(.system(size: 20)).foregroundStyle(Theme.ink3)
            }
            .accessibilityLabel(context.kind == .reply ? "Antwort abbrechen" : "Bearbeiten abbrechen")
            .accessibilityIdentifier("two.composer.cancelContext")
        }
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 16)
        .padding(.top, 10)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("two.composer.quote")
    }

    private var suggestions: some View {
        VStack(spacing: 0) {
            ForEach(model.suggestions) { member in
                Button { model.pick(member) } label: {
                    HStack(spacing: 10) {
                        Text(String(member.name.prefix(1)).uppercased())
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .frame(width: 28, height: 28)
                            .background(Theme.ink3, in: Circle())
                        VStack(alignment: .leading, spacing: 1) {
                            Text(member.name).font(Theme.Font.body).foregroundStyle(Theme.ink)
                            Text(member.userID).font(Theme.Font.footnote).foregroundStyle(Theme.ink3)
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 6)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(member.name), \(member.userID)")
                .accessibilityIdentifier("two.mention.\(member.userID)")
            }
        }
        .padding(.vertical, 4)
        .accessibilityIdentifier("two.mentions")
    }
}

/// One pick on its way to the upload preview (`sheet(item:)`, so the sheet gets this pick).
private struct ComposerBatch: Identifiable {
    let id = UUID()
    let items: [PickedAttachment]
}

/// An upload under way: its name, a progress bar and "Abbrechen".
private struct UploadRow: View {
    let upload: ComposerUpload
    @ObservedObject var sender: MediaSender
    let onCancel: (ComposerUpload) -> Void

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "arrow.up.doc").foregroundStyle(Theme.ink3)
            VStack(alignment: .leading, spacing: 4) {
                Text(upload.name).font(Theme.Font.footnote).foregroundStyle(Theme.ink2).lineLimit(1)
                if case .sending(let fraction?) = sender.state {
                    ProgressView(value: fraction).tint(Theme.teal)
                } else {
                    ProgressView(value: 0).tint(Theme.teal).opacity(0.4)
                }
            }
            Button("Abbrechen") { onCancel(upload) }
                .font(Theme.Font.footnote)
                .foregroundStyle(Theme.teal)
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("two.composer.upload")
    }
}
