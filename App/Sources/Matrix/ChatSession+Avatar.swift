//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The account's own profile picture for Ich (ios#402, moved out of ChatSession.swift unchanged):
// loading it, uploading a new one with its progress, and removing it. Other people's pictures are
// AvatarStore's.

import Foundation
import MatrixRustSDK
import UIKit

extension ChatSession {
    /// The picture behind the account's avatar URL, as a thumbnail.
    func loadAvatar() async {
        guard let url = try? await client.avatarUrl(), let source = try? MediaSource.fromUrl(url: url),
              let data = try? await client.getMediaThumbnail(mediaSource: source, width: 240, height: 240, animated: false) else {
            avatar = nil
            return
        }
        avatar = UIImage(data: data)
    }

    /// Sets the profile picture from the placed square (AvatarCrop): the JPEG goes to the media
    /// store with its progress reported, then the profile points at it. The display name stays
    /// the blog's; only the picture is the person's own choice.
    func setAvatar(jpeg: Data, image: UIImage, progress: @escaping @MainActor @Sendable (Double) -> Void) async throws {
        #if DEBUG
        // UI tests see the progress on a local server that takes 50 KB at once.
        if let delay = TestSwitches.value("IPHONEBLOG_AVATAR_UPLOAD_DELAY").flatMap(Double.init) {
            progress(0)
            try await Task.sleep(for: .seconds(delay))
        }
        #endif
        guard let request = MatrixREST.request("POST", homeserver: client.homeserver(), path: "/_matrix/media/v3/upload?filename=avatar.jpg",
                                               token: try client.session().accessToken, contentType: "image/jpeg") else { throw URLError(.badURL) }
        let (data, response) = try await URLSession.shared.upload(for: request, from: jpeg, delegate: UploadProgress(progress))
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let uri = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["content_uri"] as? String else {
            throw URLError(.badServerResponse)
        }
        _ = try await api("PUT", "/_matrix/client/v3/profile/\(MatrixREST.segment(userID))/avatar_url",
                          body: JSONSerialization.data(withJSONObject: ["avatar_url": uri]))
        progress(1)
        avatar = image
    }

    func removeAvatar() async throws {
        try await client.removeAvatar()
        avatar = nil
    }
}

/// Reports how much of an upload has gone out, on the main actor.
private final class UploadProgress: NSObject, URLSessionTaskDelegate, Sendable {
    private let report: @MainActor @Sendable (Double) -> Void
    init(_ report: @escaping @MainActor @Sendable (Double) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, task: URLSessionTask, didSendBodyData bytesSent: Int64,
                    totalBytesSent: Int64, totalBytesExpectedToSend: Int64) {
        guard totalBytesExpectedToSend > 0 else { return }
        let share = Double(totalBytesSent) / Double(totalBytesExpectedToSend)
        Task { @MainActor in report(min(0.99, share)) }
    }
}
