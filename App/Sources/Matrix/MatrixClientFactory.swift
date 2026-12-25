import Foundation
import MatrixRustSDK

/// Builds Matrix clients the same way everywhere: preset server, our store paths,
/// native sliding sync, threads on, and no end-to-end encryption setup.
enum MatrixClientFactory {
    /// The client API the app talks to. Tests and the debug settings may point elsewhere;
    /// members never see a server choice.
    static func homeserverURL(override: String? = nil) -> String {
        override ?? ProcessInfo.processInfo.environment["IPHONEBLOG_HOMESERVER"] ?? Brand.homeserverURL
    }

    /// A UI test's HTTP proxy for the client's requests: the blog fixture server, which can hold or
    /// refuse messages on their way to the test server (ThreadEchoUITests). Debug builds only.
    private static var testProxy: String? {
        #if DEBUG
        ProcessInfo.processInfo.environment["IPHONEBLOG_MATRIX_HTTP_PROXY"]
        #else
        nil
        #endif
    }

    /// `process` names the holder of the store's cross-process lock: the app and the
    /// notification extension open the same store and must not refresh tokens at once.
    /// `restoring`: a kept session's sliding-sync version (StoredSession). A client for a kept
    /// session then asks the server nothing while it is built, so it builds without a network
    /// (ios#573); discovery asked for the server's versions and failed offline.
    static func makeClient(homeserverURL: String,
                           storeID: String,
                           sessionDelegate: ClientSessionDelegate? = nil,
                           process: String = "app",
                           restoring slidingSyncVersion: String? = nil) async throws -> Client {
        let paths = try StorePaths(storeID: storeID)
        var builder = ClientBuilder()
            .homeserverUrl(url: homeserverURL)
            .sqliteStore(config: SqliteStoreBuilder(dataPath: paths.data.path, cachePath: paths.cache.path))
            .slidingSyncVersionBuilder(versionBuilder: versionBuilder(restoring: slidingSyncVersion))
            // No encryption in this community: never create cross-signing keys or backups,
            // so a new device has nothing to confirm.
            .autoEnableCrossSigning(autoEnableCrossSigning: false)
            .autoEnableBackups(autoEnableBackups: false)
            .threadsEnabled(enabled: true, threadSubscriptions: false)
            .crossProcessLockConfig(crossProcessLockConfig: .multiProcess(holderName: process))
            .httpSettings(settings: HttpSettings(proxy: testProxy, userAgent: userAgent(appName: Brand.appName, version: Bundle.main.shortVersion)))
        if let sessionDelegate {
            builder = builder.setSessionDelegate(sessionDelegate: sessionDelegate)
        }
        return try await builder.build()
    }

    /// Discovery for a new sign-in. A kept session brings its version, and `.none` lets the SDK
    /// take the session's own; a kept "none" (no sliding sync then) still discovers.
    static func versionBuilder(restoring version: String?) -> SlidingSyncVersionBuilder {
        guard let version, version != "none" else { return .discoverUnstable }
        return .none
    }

    /// A client for one short job beside the app: the notification extension filling a push, the
    /// share extension posting, a push's button run in the background (ios#403). The keychain's
    /// session on the shared store, only `roomID` loaded, `process` as the holder of the store's
    /// cross-process lock, so it never refreshes the token at the same moment as another client.
    /// Nil when no one is signed in.
    static func standaloneClient(roomID: String, store: SessionStore = SessionStore(),
                                 process: String) async throws -> (client: Client, session: StoredSession)? {
        guard let stored = store.load() else { return nil }
        let client = try await makeClient(homeserverURL: stored.homeserverURL,
                                          storeID: stored.storeID,
                                          sessionDelegate: KeychainSessionDelegate(store: store, storeID: stored.storeID),
                                          process: process,
                                          restoring: stored.slidingSyncVersion)
        try await client.restoreSessionWith(session: stored.sdkSession, roomLoadSettings: .one(roomId: roomID))
        return (client, stored)
    }

    /// The User-Agent on every request, in visible ASCII only. MAS refuses any other byte in it
    /// with a plain-text 400 ("invalid HTTP header (user-agent)") the SDK cannot parse: from
    /// build 475 the beta app's name "iPhoneBlog β" stopped every sign-in and every token
    /// refresh, and signed people out (2026-12-04). "β" becomes "Beta", anything else goes.
    static func userAgent(appName: String, version: String) -> String {
        let spelled = "\(appName.replacingOccurrences(of: "β", with: "Beta"))/\(version) iOS"
        return String(String.UnicodeScalarView(spelled.unicodeScalars.filter { $0.value >= 0x20 && $0.value < 0x7F }))
    }

    static func deleteStore(storeID: String) {
        guard let paths = try? StorePaths(storeID: storeID) else { return }
        try? FileManager.default.removeItem(at: paths.data)
        try? FileManager.default.removeItem(at: paths.cache)
    }
}

struct StorePaths {
    let data: URL
    let cache: URL

    init(storeID: String) throws {
        let fm = FileManager.default
        if let shared = SharedStorage.containerURL {
            // Shared with the notification extension, which reads the same store.
            data = shared.appending(path: "Library/Application Support/matrix/\(storeID)", directoryHint: .isDirectory)
            cache = shared.appending(path: "Library/Caches/matrix/\(storeID)", directoryHint: .isDirectory)
        } else {
            let support = try fm.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            let caches = try fm.url(for: .cachesDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
            data = support.appending(path: "matrix/\(storeID)", directoryHint: .isDirectory)
            cache = caches.appending(path: "matrix/\(storeID)", directoryHint: .isDirectory)
        }
        try fm.createDirectory(at: data, withIntermediateDirectories: true)
        try fm.createDirectory(at: cache, withIntermediateDirectories: true)
        // Plaintext Matrix message history re-syncs from the server; keep it out of iCloud/iTunes backups.
        var backup = URLResourceValues()
        backup.isExcludedFromBackup = true
        var dataURL = data
        var cacheURL = cache
        try? dataURL.setResourceValues(backup)
        try? cacheURL.setResourceValues(backup)
    }
}

extension Bundle {
    var shortVersion: String {
        object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }
}
