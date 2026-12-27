import XCTest
@testable import iphoneblog

/// The progress service's client against a mock of its API (infra ADR-0001 §3).
@MainActor
final class ProgressSyncTests: XCTestCase {
    private var defaults: UserDefaults!
    private var clock = Date(timeIntervalSince1970: 1_764_930_000)

    override func setUp() async throws {
        defaults = UserDefaults(suiteName: "ProgressSyncTests")
        defaults.removePersistentDomain(forName: "ProgressSyncTests")
        ProgressStub.reset()
    }

    private func make(signedIn: Bool = true) -> (PlaybackProgress, ProgressSync) {
        let progress = PlaybackProgress(defaults: defaults, now: { [unowned self] in clock })
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ProgressStub.self]
        let sync = ProgressSync(progress: progress, session: URLSession(configuration: configuration),
                                defaults: defaults, now: { [unowned self] in clock }, observeApp: false)
        // The tests send by hand; the automatic send after a change is ProgressSync.changed.
        progress.flushHook = nil
        if signedIn {
            sync.account = { .init(base: URL(string: "https://matrix.example")!, token: "mat_t", user: "@a:example") }
        }
        return (progress, sync)
    }

    private func json(_ object: Any) -> Data { try! JSONSerialization.data(withJSONObject: object) }

    func testStartCountsFromFiveSecondsAndSeenFrom95Percent() {
        let (progress, _) = make(signedIn: false)
        progress.record("v", position: 4, duration: 1000)
        XCTAssertNil(progress.label("v"))
        progress.record("v", position: 5, duration: 1000)
        XCTAssertEqual(progress.label("v"), "Weiter ab 0:05")
        progress.record("v", position: 949, duration: 1000)
        XCTAssertEqual(progress.label("v"), "Weiter ab 15:49")
        progress.record("v", position: 950, duration: 1000)
        XCTAssertEqual(progress.label("v"), "Gesehen")
        XCTAssertEqual(progress.entry("v")?.position, 0)
    }

    func testRecordStampsTimeAndMarksPendingButNotCardVideos() {
        let (progress, _) = make(signedIn: false)
        progress.record("podcast-65766", position: 912, duration: 3105)
        progress.record("card-abc", position: 30, duration: 60)
        XCTAssertEqual(progress.entry("podcast-65766")?.at, 1_764_930_000_000)
        XCTAssertEqual(progress.pending, ["podcast-65766"])
        XCTAssertFalse(PlaybackProgress.syncs("card-abc"))
        XCTAssertFalse(PlaybackProgress.syncs("a/b"))
        XCTAssertTrue(PlaybackProgress.syncs("iphoneblog_one_527_kalenderwochen"))
    }

    func testOldEntriesAreUploadedOnceOnTheFirstRun() async throws {
        // Saved by a build before sync: no `at`, no pending list.
        let old = ["gw-1": ["position": 100.0, "duration": 600.0, "finished": false],
                   "card-x": ["position": 10.0, "duration": 60.0, "finished": false]]
        defaults.set(json(old), forKey: "one.playback")
        let (progress, sync) = make()
        XCTAssertEqual(progress.pending, ["gw-1"])
        XCTAssertEqual(progress.entry("gw-1")?.at, 1_764_930_000_000)
        ProgressStub.handler = { request in
            return (200, self.json(["items": [:]]))
        }
        await sync.push()
        XCTAssertEqual(ProgressStub.requests.count, 1)
        let body = try XCTUnwrap(ProgressStub.bodies.first)
        let items = try XCTUnwrap((try JSONSerialization.jsonObject(with: body) as? [String: Any])?["items"] as? [String: Any])
        XCTAssertEqual(Array(items.keys), ["gw-1"])
        XCTAssertTrue(progress.pending.isEmpty)
        // A second instance (relaunch) does not mark them again.
        let again = PlaybackProgress(defaults: defaults)
        XCTAssertTrue(again.pending.isEmpty)
    }

    func testPutCarriesTheContractAndClearsPending() async throws {
        let (progress, sync) = make()
        progress.record("iphoneblog_one_527", position: 372.4, duration: 1830)
        ProgressStub.handler = { _ in (200, self.json(["items": [:]])) }
        await sync.push()
        let request = try XCTUnwrap(ProgressStub.requests.first)
        XCTAssertEqual(request.url?.absoluteString, "https://matrix.example/_iphoneblog/v1/progress")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer mat_t")
        let body = try XCTUnwrap(ProgressStub.bodies.first)
        let sent = try JSONDecoder().decode([String: [String: ProgressWire.Item]].self, from: body)
        XCTAssertEqual(sent["items"]?["iphoneblog_one_527"]?.pos, 372.4)
        XCTAssertEqual(sent["items"]?["iphoneblog_one_527"]?.dur, 1830)
        XCTAssertEqual(sent["items"]?["iphoneblog_one_527"]?.done, false)
        XCTAssertEqual(sent["items"]?["iphoneblog_one_527"]?.at, 1_764_930_000_000)
        XCTAssertTrue(progress.pending.isEmpty)
    }

    func testGetSinceTakesWhatIsNewerAndKeepsWhatIsNewerHere() async throws {
        let (progress, sync) = make()
        progress.record("mine", position: 100, duration: 1000)   // at …000
        ProgressStub.handler = { request in
            if request.httpMethod == "GET" {
                return (200, self.json(["now": 1_764_930_100_000, "items": [
                    "mine": ["pos": 50, "dur": 1000, "done": false, "at": 1_764_929_000_000],   // older
                    "theirs": ["pos": 600, "dur": 1200, "done": false, "at": 1_764_929_500_000],
                ]]))
            }
            return (200, self.json(["items": [:]]))
        }
        await sync.sync()
        XCTAssertEqual(progress.entry("mine")?.position, 100)
        XCTAssertEqual(progress.label("theirs"), "Weiter ab 10:00")
        XCTAssertFalse(progress.pending.contains("theirs"))
        // Ours was newer: it went up after the GET.
        XCTAssertEqual(ProgressStub.requests.map(\.httpMethod), ["GET", "PUT"])
        XCTAssertNil(ProgressStub.requests[0].url?.query)
        // The next GET asks only for what changed since the server's `now`.
        clock += 60
        await sync.sync()
        XCTAssertEqual(ProgressStub.requests.last?.url?.query, "since=1764930100000")
    }

    func testSignedOutStaysLocal() async {
        let (progress, sync) = make(signedIn: false)
        progress.record("v", position: 100, duration: 1000)
        await sync.sync()
        await sync.push()
        XCTAssertTrue(ProgressStub.requests.isEmpty)
        XCTAssertEqual(progress.pending, ["v"])
    }

    func testFailureKeepsPendingAndBacksOff() async {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        ProgressStub.handler = { _ in (404, Data()) }
        await sync.push()
        XCTAssertEqual(progress.pending, ["v"])
        XCTAssertEqual(ProgressStub.requests.count, 1)
        // The service is not there: no new request for ten minutes.
        clock += 300
        await sync.push()
        XCTAssertEqual(ProgressStub.requests.count, 1)
        clock += 301
        ProgressStub.handler = { _ in (200, self.json(["items": [:]])) }
        await sync.push()
        XCTAssertEqual(ProgressStub.requests.count, 2)
        XCTAssertTrue(progress.pending.isEmpty)
    }

    func testSendsAtMost200EntriesARequest() async {
        let (progress, sync) = make()
        for index in 0..<250 { progress.record("e\(index)", position: 100, duration: 1000) }
        ProgressStub.handler = { _ in (200, self.json(["items": [:]])) }
        await sync.push()
        XCTAssertEqual(ProgressStub.requests.count, 2)
        XCTAssertTrue(progress.pending.isEmpty)
    }

    func testDeleteAllClearsHereAndOnTheServer() async {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        progress.record("card-x", position: 10, duration: 60)
        ProgressStub.handler = { _ in (204, Data()) }
        let confirmed = await sync.deleteAll()
        XCTAssertTrue(confirmed)
        XCTAssertNil(progress.entry("v"))
        XCTAssertNotNil(progress.entry("card-x"))
        XCTAssertEqual(ProgressStub.requests.map(\.httpMethod), ["DELETE"])
        XCTAssertEqual(ProgressStub.requests.first?.url?.path, "/_iphoneblog/v1/progress")
    }

    func testDeleteWaitsForTheServerWhenItIsDown() async {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        ProgressStub.handler = { _ in (503, Data()) }
        let confirmed = await sync.deleteAll()
        XCTAssertFalse(confirmed)
        XCTAssertNil(progress.entry("v"))
        // The next sync sends the DELETE before anything else.
        ProgressStub.handler = { request in
            request.httpMethod == "DELETE" ? (204, Data()) : (200, self.json(["items": [:], "now": 1]))
        }
        clock += 3600
        await sync.sync()
        XCTAssertEqual(ProgressStub.requests.map(\.httpMethod), ["DELETE", "DELETE", "GET"])
    }

    func testAChangeWhileSendingStaysPending() async {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        ProgressStub.handler = { _ in
            // The player moves on while the PUT is out.
            DispatchQueue.main.sync { MainActor.assumeIsolated { self.clock += 1; progress.record("v", position: 120, duration: 1000) } }
            return (200, self.json(["items": [:]]))
        }
        await sync.push()
        XCTAssertEqual(progress.pending, ["v"])
    }

    /// A trigger that arrives while a request runs queues its own work: a sync during a PUT
    /// still fetches (it used to rerun the PUT and fetch nothing).
    func testASyncDuringAPutStillFetches() async {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        ProgressStub.handler = { request in
            if request.httpMethod == "PUT", ProgressStub.requests.count == 1 { Self.trigger { await sync.sync() } }
            return (200, self.json(["items": [:], "now": 1]))
        }
        await sync.push()
        XCTAssertEqual(ProgressStub.requests.map(\.httpMethod), ["PUT", "GET"])
        XCTAssertTrue(progress.pending.isEmpty)
    }

    /// A pause during the launch GET still sends its PUT, and the caller waits for it (the
    /// background task must not end before its PUT went out).
    func testAPushDuringAGetStillSends() async {
        let (progress, sync) = make()
        let pushed = expectation(description: "the queued push returned after its PUT")
        ProgressStub.handler = { request in
            if request.httpMethod == "GET" {
                Self.trigger {
                    await MainActor.run { progress.record("v", position: 100, duration: 1000) }
                    await sync.push()
                    // By the time push() returns, its PUT has gone out.
                    XCTAssertEqual(ProgressStub.requests.last?.httpMethod, "PUT")
                    pushed.fulfill()
                }
            }
            return (200, self.json(["items": [:], "now": 1]))
        }
        await sync.sync()
        await fulfillment(of: [pushed], timeout: 5)
        XCTAssertEqual(ProgressStub.requests.map(\.httpMethod), ["GET", "PUT"])
        XCTAssertTrue(progress.pending.isEmpty)
    }

    // MARK: An expired token

    /// The service answering 401 to every token but "new".
    private func expired(_ request: URLRequest) -> (Int, Data) {
        guard request.value(forHTTPHeaderField: "Authorization") == "Bearer new" else { return (401, Data()) }
        return request.httpMethod == "DELETE" ? (204, Data()) : (200, json(["items": [:], "now": 1]))
    }

    private func use(_ refresh: @escaping TokenRetry.Refresh, in sync: ProgressSync) {
        sync.account = { .init(base: URL(string: "https://matrix.example")!, token: "old", user: "@a:example", refresh: refresh) }
    }

    private func positions(_ body: Data?) throws -> [String: Double] {
        let sent = try JSONDecoder().decode([String: [String: ProgressWire.Item]].self, from: XCTUnwrap(body))
        return try XCTUnwrap(sent["items"]).mapValues(\.pos)
    }

    func testAnExpiredTokenIsRefreshedAndThePlacesGoUpAtOnce() async throws {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        use({ _ in .fresh("new") }, in: sync)
        ProgressStub.handler = { self.expired($0) }
        await sync.push()
        XCTAssertEqual(ProgressStub.requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer old", "Bearer new"])
        XCTAssertEqual(try positions(ProgressStub.bodies.last), ["v": 100])
        XCTAssertTrue(progress.pending.isEmpty)
    }

    /// The GET and the DELETE take the same way.
    func testAnExpiredTokenDoesNotHoldBackTheDeleteOrTheFetch() async {
        let (_, sync) = make()
        use({ _ in .fresh("new") }, in: sync)
        ProgressStub.handler = { self.expired($0) }
        let confirmed = await sync.deleteAll()
        XCTAssertTrue(confirmed)
        await sync.sync()
        XCTAssertEqual(ProgressStub.requests.map(\.httpMethod), ["DELETE", "DELETE", "GET", "GET"])
    }

    /// Neither a refusal nor no answer loses a place: it stays here and goes up later, as it is then.
    func testWithoutAFreshTokenThePlacesWaitAndTheNewestGoesUp() async throws {
        for outcome in [TokenRetry.Refreshed.noAnswer, .refused] {
            defaults.removePersistentDomain(forName: "ProgressSyncTests")
            ProgressStub.reset()
            let (progress, sync) = make()
            progress.record("v", position: 100, duration: 1000)
            use({ _ in outcome }, in: sync)
            ProgressStub.handler = { self.expired($0) }
            await sync.push()
            XCTAssertEqual(ProgressStub.requests.count, 1, "\(outcome)")
            XCTAssertEqual(progress.pending, ["v"], "\(outcome)")
            XCTAssertEqual(progress.entry("v")?.position, 100, "\(outcome)")
            clock += 16
            progress.record("v", position: 140, duration: 1000)
            use({ _ in .fresh("new") }, in: sync)
            await sync.push()
            XCTAssertEqual(try positions(ProgressStub.bodies.last), ["v": 140], "\(outcome)")
            XCTAssertTrue(progress.pending.isEmpty, "\(outcome)")
        }
    }

    /// The player moves on while the token is refreshed: the request goes out with the older
    /// place, and the newer one still follows.
    func testAPlaceFromDuringTheRefreshIsNotLost() async throws {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        use({ _ in
            await MainActor.run { self.clock += 1; progress.record("v", position: 120, duration: 1000) }
            return .fresh("new")
        }, in: sync)
        ProgressStub.handler = { request in
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer new" else { return (401, Data()) }
            // The service answers with what it stored.
            return (200, ProgressStub.bodies.last ?? Data())
        }
        await sync.push()
        XCTAssertEqual(progress.entry("v")?.position, 120, "the older place came back")
        XCTAssertEqual(progress.pending, ["v"])
        await sync.push()
        XCTAssertEqual(try positions(ProgressStub.bodies.last), ["v": 120])
        XCTAssertTrue(progress.pending.isEmpty)
    }

    /// "Wiedergabeverlauf löschen" while a request waits for its token: the places do not go up again.
    func testPlacesDeletedDuringTheRefreshStayDeleted() async {
        let (progress, sync) = make()
        progress.record("v", position: 100, duration: 1000)
        use({ _ in
            if ProgressStub.requests.count == 1 { _ = await sync.deleteAll() }
            return .fresh("new")
        }, in: sync)
        ProgressStub.handler = { self.expired($0) }
        await sync.push()
        XCTAssertEqual(ProgressStub.requests.map(\.httpMethod), ["PUT", "DELETE", "DELETE"])
        XCTAssertNil(progress.entry("v"))
        XCTAssertTrue(progress.pending.isEmpty)
    }

    // MARK: Two accounts on one device (ios#594)

    /// `user` signs in, with a token of their own name.
    private func signIn(_ user: String, _ sync: ProgressSync) {
        sync.account = { .init(base: URL(string: "https://matrix.example")!, token: user, user: "@\(user):example") }
    }

    /// What went out: "DELETE a" is a deletion with a's token.
    private var sent: [String] {
        ProgressStub.requests.map { "\($0.httpMethod ?? "") \($0.value(forHTTPHeaderField: "Authorization")?.dropFirst(7) ?? "")" }
    }

    private func answer(_ request: URLRequest) -> (Int, Data) {
        request.httpMethod == "DELETE" ? (204, Data()) : (200, json(["items": [:], "now": 1]))
    }

    func testAWaitingDeletionNeverGoesOutForTheNextAccount() async {
        let (_, sync) = make()
        signIn("a", sync)
        ProgressStub.handler = { _ in (503, Data()) }
        let confirmed = await sync.deleteAll()
        XCTAssertFalse(confirmed)
        ProgressStub.reset()
        ProgressStub.handler = { self.answer($0) }
        signIn("b", sync)
        clock += 3600
        await sync.sync()
        XCTAssertEqual(sent, ["GET b"])
    }

    func testUnsentPlacesNeverGoToTheNextAccount() async {
        let (progress, sync) = make()
        signIn("a", sync)
        ProgressStub.handler = { _ in (503, Data()) }
        progress.record("v", position: 100, duration: 1000)
        progress.record("card-x", position: 10, duration: 60)
        await sync.push()
        ProgressStub.reset()
        ProgressStub.handler = { self.answer($0) }
        signIn("b", sync)
        clock += 3600
        await sync.sync()
        XCTAssertEqual(sent, ["GET b"])
        XCTAssertNil(progress.entry("v"), "b sees a's place")
        XCTAssertNotNil(progress.entry("card-x"), "a card's video belongs to the device")
    }

    func testAnAccountThatComesBackGetsItsPlacesAndItsDeletion() async throws {
        let (progress, sync) = make()
        signIn("a", sync)
        ProgressStub.handler = { _ in (503, Data()) }
        _ = await sync.deleteAll()
        progress.record("after", position: 100, duration: 1000)
        ProgressStub.handler = { self.answer($0) }
        signIn("b", sync)
        clock += 3600
        await sync.sync()
        progress.record("b", position: 200, duration: 1000)
        await sync.push()
        ProgressStub.reset()
        ProgressStub.handler = { self.answer($0) }
        // The app was closed in between.
        let (later, laterSync) = make()
        signIn("a", laterSync)
        await laterSync.sync()
        XCTAssertEqual(sent, ["DELETE a", "GET a", "PUT a"])
        XCTAssertEqual(try positions(ProgressStub.bodies.last), ["after": 100])
        XCTAssertEqual(later.label("after"), "Weiter ab 1:40")
        XCTAssertNil(later.entry("b"), "a sees b's place")
        // Sent once.
        await laterSync.sync()
        XCTAssertEqual(sent.last, "GET a")
    }

    /// The first start after the update: whose the old marker is, nobody knows, so it goes. The
    /// places stay and go to the account signed in.
    func testTheUpdateDropsTheOldMarkerAndKeepsThePlaces() async throws {
        defaults.set(json(["v": ["position": 100.0, "duration": 1000.0, "finished": false, "at": 1_764_929_000_000.0],
                           "sent": ["position": 50.0, "duration": 1000.0, "finished": false, "at": 1_764_928_000_000.0]]), forKey: "one.playback")
        defaults.set(["v"], forKey: "one.playback.pending")
        defaults.set(true, forKey: "one.playback.seeded")
        defaults.set(true, forKey: "one.playback.deleteAll")
        let (progress, sync) = make(signedIn: false)
        await sync.sync()
        XCTAssertTrue(ProgressStub.requests.isEmpty)
        XCTAssertEqual(progress.label("v"), "Weiter ab 1:40")
        ProgressStub.handler = { self.answer($0) }
        signIn("a", sync)
        await sync.sync()
        XCTAssertEqual(sent, ["GET a", "PUT a"])
        XCTAssertEqual(try positions(ProgressStub.bodies.last), ["v": 100])
        XCTAssertEqual(progress.label("v"), "Weiter ab 1:40")
        XCTAssertEqual(progress.label("sent"), "Weiter ab 0:50")
    }

    /// The account changes while a request is out: the answer is not the new account's.
    func testAnAnswerForTheLastAccountIsNotTheNextOnes() async {
        let (progress, sync) = make()
        signIn("a", sync)
        ProgressStub.handler = { request in
            guard request.value(forHTTPHeaderField: "Authorization") == "Bearer a" else { return self.answer(request) }
            Self.trigger { self.signIn("b", sync); progress.use("@b:example") }
            return (200, self.json(["now": 1, "items": ["theirs": ["pos": 600, "dur": 1200, "done": false, "at": 1_764_929_500_000]]]))
        }
        await sync.sync()
        XCTAssertNil(progress.entry("theirs"), "b got a's place")
        // b's own fetch follows at once.
        XCTAssertEqual(sent, ["GET a", "GET b"])
    }

    /// A player of the last account that is still there saves nothing for the next one.
    func testAPlayerOfTheLastAccountSavesNothingForTheNext() {
        let (progress, _) = make(signedIn: false)
        progress.use("@a:example")
        progress.record("v", position: 100, duration: 1000)
        let player = EpisodePlayer(videoID: "v", durationS: 1000, captions: nil, progress: progress, resolveFile: { nil })
        progress.use("@b:example")
        player.record()
        XCTAssertNil(progress.entry("v"))
        XCTAssertTrue(progress.pending.isEmpty)
        progress.use("@a:example")
        XCTAssertEqual(progress.entry("v")?.position, 100)
    }

    /// Starts `work` on the main actor from the stub's thread and gives it time to queue
    /// itself before the stub answers.
    nonisolated private static func trigger(_ work: @escaping @MainActor () async -> Void) {
        let queued = DispatchSemaphore(value: 0)
        DispatchQueue.main.async { Task { @MainActor in queued.signal(); await work() } }
        queued.wait()
        Thread.sleep(forTimeInterval: 0.3)
    }
}

/// Answers the client's requests from a closure; records what it sent.
final class ProgressStub: URLProtocol {
    nonisolated(unsafe) static var handler: (URLRequest) -> (Int, Data) = { _ in (200, Data()) }
    nonisolated(unsafe) static var requests: [URLRequest] = []
    nonisolated(unsafe) static var bodies: [Data] = []

    static func reset() {
        handler = { _ in (200, Data()) }
        requests = []
        bodies = []
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        Self.requests.append(request)
        if let stream = request.httpBodyStream {
            stream.open()
            var data = Data()
            let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            while stream.hasBytesAvailable {
                let read = stream.read(buffer, maxLength: 4096)
                if read <= 0 { break }
                data.append(buffer, count: read)
            }
            buffer.deallocate()
            stream.close()
            Self.bodies.append(data)
        } else if let body = request.httpBody {
            Self.bodies.append(body)
        }
        let (status, data) = Self.handler(request)
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: data)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
