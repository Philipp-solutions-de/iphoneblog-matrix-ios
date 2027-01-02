//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// Profile pictures as the server's small square crop (hub#151, Thorsten 2026-12-23: "Ja, beide").
//
// The SDK asks for every thumbnail with the method "scale". For a small avatar Synapse answers
// with its 320 × 240 copy, about 10 to 30 kB, for a picture drawn 32 pt wide. Synapse also makes
// a 96 × 96 "crop" of every picture by default, about 3 to 4 kB, which the SDK cannot ask for.
// This asks for it by hand where it is sharp enough: a square avatar of at most 96 pixels (the
// timeline's 32 pt at 3x, read receipts, thread summaries, the 20 and 28 pt avatars of our own
// lists). A larger one keeps the old copy, so nothing is drawn blurred.
//
// The crops are kept on disk by their mxc address (an address never changes its picture), as the
// SDK kept its thumbnails, so a new start does not load them again. Anything that fails (no
// token, a refused or empty answer) gives nil, and the caller loads as before through the SDK.
// Shared by the app (AvatarStore) and ChatKit (AvatarThumbLoader), as MatrixREST.

import Foundation

nonisolated enum AvatarThumb {
    /// Synapse's default square crop (DEFAULT_THUMBNAIL_SIZES).
    static let pixels: UInt = 96

    /// Whether a thumbnail of `width` × `height` pixels is one the crop serves: square, at most 96.
    static func serves(width: UInt, height: UInt) -> Bool {
        width == height && width > 0 && width <= pixels
    }

    /// The crop's path on the homeserver for an mxc address; nil for anything else.
    static func path(for mxc: String) -> String? {
        guard mxc.hasPrefix("mxc://") else { return nil }
        let parts = mxc.dropFirst(6).split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        return "/_matrix/client/v1/media/thumbnail/\(MatrixREST.segment(String(parts[0])))/\(MatrixREST.segment(String(parts[1])))"
            + "?width=\(pixels)&height=\(pixels)&method=crop"
    }

    /// The crop of `mxc`: from the disk, else from the server (and then kept). Nil when it fails.
    static func load(_ mxc: String, homeserver: String, token: String?) async -> Data? {
        await store.load(mxc, homeserver: homeserver, token: token)
    }

    /// Signing out: no crop of the last account stays.
    static func clear() {
        Task { await store.clear() }
    }

    static let store = AvatarThumbStore(folder: FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("avatar-crops", isDirectory: true))
}

/// The crops on disk, and one download per address at a time.
actor AvatarThumbStore {
    private let folder: URL
    private let session: URLSession
    private var loading: [String: Task<Data?, Never>] = [:]
    /// The downloads this store made, for the tests.
    private(set) var downloads = 0

    init(folder: URL, session: URLSession = .shared) {
        self.folder = folder
        self.session = session
    }

    func load(_ mxc: String, homeserver: String, token: String?) async -> Data? {
        guard let path = AvatarThumb.path(for: mxc) else { return nil }
        let file = folder.appendingPathComponent(MatrixREST.segment(mxc))
        if let kept = try? Data(contentsOf: file), !kept.isEmpty { return kept }
        if let running = loading[mxc] { return await running.value }
        guard let token, let request = MatrixREST.request(homeserver: homeserver, path: path, token: token) else { return nil }
        downloads += 1
        let session = session, folder = folder
        let task = Task<Data?, Never> {
            guard let answer = try? await MatrixREST.send(request, session: session), answer.ok, !answer.data.isEmpty else { return nil }
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try? answer.data.write(to: file, options: .atomic)
            return answer.data
        }
        loading[mxc] = task
        let data = await task.value
        loading[mxc] = nil
        return data
    }

    func clear() {
        loading = [:]
        try? FileManager.default.removeItem(at: folder)
    }
}
