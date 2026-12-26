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
    /// The picture behind the account's avatar URL, as a thumbnail. False when the server gave
    /// no answer (ios#607): no picture set is an answer, and so is a refusal; a failed request is not.
    @discardableResult
    func loadAvatar() async -> Bool {
        let url: String?
        do { url = try await client.avatarUrl() } catch { return Self.isRefusal(error) }
        guard let url, let source = try? MediaSource.fromUrl(url: url) else {
            avatar = nil
            return true
        }
        guard let data = try? await client.getMediaThumbnail(mediaSource: source, width: 240, height: 240, animated: false) else {
            return false
        }
        avatar = UIImage(data: data)
        return true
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
        let uri = try await Self.uploadAvatar(jpeg, homeserver: client.homeserver(), token: client.session().accessToken,
                                              refresh: tokenRefresh, progress: progress)
        _ = try await api("PUT", "/_matrix/client/v3/profile/\(MatrixREST.segment(userID))/avatar_url",
                          body: JSONSerialization.data(withJSONObject: ["avatar_url": uri]))
        progress(1)
        avatar = image
    }

    /// The JPEG in the media store; returns its mxc address. Only a 401 sends it again, once, with
    /// a fresh token: the store kept nothing then. After any other failure it may have the picture.
    static func uploadAvatar(_ jpeg: Data, homeserver: String, token: String, refresh: TokenRetry.Refresh, http: URLSession = .shared,
                             progress: @escaping @MainActor @Sendable (Double) -> Void) async throws -> String {
        let (data, response) = try await TokenRetry.send(token: token, refresh: refresh,
                                                         status: { ($0.1 as? HTTPURLResponse)?.statusCode ?? 0 }) { token in
            guard let request = MatrixREST.request("POST", homeserver: homeserver, path: "/_matrix/media/v3/upload?filename=avatar.jpg",
                                                   token: token, contentType: "image/jpeg") else { throw URLError(.badURL) }
            return try await http.upload(for: request, from: jpeg, delegate: UploadProgress(progress))
        }
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode),
              let uri = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["content_uri"] as? String else {
            throw URLError(.badServerResponse)
        }
        return uri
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
