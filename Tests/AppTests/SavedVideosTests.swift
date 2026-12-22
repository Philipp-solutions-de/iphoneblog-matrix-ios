import XCTest
@testable import iphoneblog

/// "Gespeichert" (hub#153): the format the web chat shares, two devices at the same time, and
/// saved episodes behind the loaded pages.
@MainActor
final class SavedVideosTests: XCTestCase {
    private typealias Entry = SavedVideoList.Entry

    // MARK: The format

    /// The documented content (docs/architecture.md, the web chat's README.md) reads and writes back.
    func testTheDocumentedContentReadsAndWritesBack() throws {
        let json = #"{"version":1,"videos":{"65744":{"saved":true,"ts":1766400000000,"published":"2026-10-15T13:31:08Z"},"65700":{"saved":false,"ts":1766400000001}},"later":{"a":1}}"#
        let content = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        let list = try XCTUnwrap(SavedVideoList(content: content))
        XCTAssertEqual(list.entries, [65744: Entry(saved: true, ts: 1_766_400_000_000, published: "2026-10-15T13:31:08Z"),
                                      65700: Entry(saved: false, ts: 1_766_400_000_001, published: nil)])
        // Another key of the content stays, and `saved` stays a JSON boolean.
        XCTAssertEqual(list.content(base: content) as NSDictionary, content as NSDictionary)
        let written = String(decoding: try JSONSerialization.data(withJSONObject: list.content(base: [:])), as: UTF8.self)
        XCTAssertTrue(written.contains(#""saved":true"#) && written.contains(#""saved":false"#), written)
    }

    /// One list as each client puts it on the wire, byte for byte. The web chat's
    /// test/savedvideos.test.ts holds the same two texts and checks the other half: it writes
    /// `webWrote` and reads `appWrote`. Change them in both repositories or in neither.
    private static let webWrote = #"{"version":1,"videos":{"65700":{"saved":false,"ts":1766400100000,"published":"2026-10-08T06:00:00Z"},"65744":{"saved":true,"ts":1766400000000,"published":"2026-10-15T13:31:08Z"},"65766":{"saved":true,"ts":1766400200001}}}"#
    private static let appWrote = #"{"version":1,"videos":{"65700":{"published":"2026-10-08T06:00:00Z","saved":false,"ts":1766400100000},"65744":{"published":"2026-10-15T13:31:08Z","saved":true,"ts":1766400000000},"65766":{"saved":true,"ts":1766400200001}}}"#
    private static let sample = SavedVideoList([
        65744: Entry(saved: true, ts: 1_766_400_000_000, published: "2026-10-15T13:31:08Z"),
        65700: Entry(saved: false, ts: 1_766_400_100_000, published: "2026-10-08T06:00:00Z"),
        65766: Entry(saved: true, ts: 1_766_400_200_001, published: nil),
    ])

    func testTheListTheWebChatWroteReads() throws {
        let content = try JSONSerialization.jsonObject(with: Data(Self.webWrote.utf8)) as? [String: Any]
        let list = try XCTUnwrap(SavedVideoList(content: content))
        XCTAssertEqual(list, Self.sample)
        XCTAssertEqual(list.saved.map(\.postID), [65766, 65744])
    }

    func testTheListForTheWebChatIsWrittenByteForByte() throws {
        let data = try SavedVideoList.data(Self.sample.content(base: [:]))
        XCTAssertEqual(String(decoding: data, as: UTF8.self), Self.appWrote)
    }

    func testEntriesThatAreNoneAreLeftOut() throws {
        let json = #"{"version":1,"videos":{"1":{"saved":1,"ts":5},"2":{"saved":true,"ts":1.5},"3":{"saved":true},"x":{"saved":true,"ts":5},"04":{"saved":true,"ts":5},"5":7,"6":{"saved":true,"ts":5,"published":"gestern"}}}"#
        let content = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any])
        XCTAssertEqual(SavedVideoList(content: content)?.entries, [6: Entry(saved: true, ts: 5, published: nil)])
    }

    /// No content is an empty list; a later version or something else is not ours to write over.
    func testAContentThisVersionCannotReadIsNil() {
        XCTAssertEqual(SavedVideoList(content: nil)?.entries, [:])
        XCTAssertEqual(SavedVideoList(content: [:])?.entries, [:])
        XCTAssertNil(SavedVideoList(content: ["version": 2, "videos": [String: Any]()]))
        XCTAssertNil(SavedVideoList(content: ["videos": [String: Any]()]))
        XCTAssertNil(SavedVideoList(content: ["version": 1, "videos": [1, 2]]))
    }

    // MARK: Two lists

    func testTheNewerEntryWinsAndATieRemoves() {
        let one = SavedVideoList([1: Entry(saved: true, ts: 10), 2: Entry(saved: true, ts: 10), 3: Entry(saved: true, ts: 10)])
        let two = SavedVideoList([1: Entry(saved: false, ts: 20), 2: Entry(saved: false, ts: 5), 3: Entry(saved: false, ts: 10), 4: Entry(saved: true, ts: 1)])
        for merged in [one.merged(with: two), two.merged(with: one)] {
            XCTAssertEqual(merged.entries.mapValues(\.saved), [1: false, 2: true, 3: false, 4: true])
        }
    }

    func testLastSavedFirstAndTheLimits() {
        XCTAssertEqual(SavedVideoList([1: Entry(saved: true, ts: 1), 2: Entry(saved: true, ts: 3), 3: Entry(saved: true, ts: 3),
                                       4: Entry(saved: false, ts: 9)]).saved.map(\.postID), [3, 2, 1])
        var many: [Int: Entry] = [:]
        for id in 1...310 { many[id] = Entry(saved: true, ts: Int64(id)) }
        for id in 1001...1110 { many[id] = Entry(saved: false, ts: Int64(id)) }
        let kept = SavedVideoList(many).merged(with: SavedVideoList()).entries
        XCTAssertEqual(kept.values.filter(\.saved).count, 300)
        XCTAssertEqual(kept.count, 400)
        XCTAssertNil(kept[10])
        XCTAssertNil(kept[1010])
    }

    // MARK: Two devices

    /// A server and a device's copy of it, which the sync brings later.
    private final class Server {
        var content: [String: Any] = [:]
        var puts = 0
        var fails = false
        /// Runs once after the next fetch: another device writes between our read and our write.
        var meanwhile: (() -> Void)?

        func io(now: Date = Date(timeIntervalSince1970: 1000)) -> SavedVideos.IO {
            SavedVideos.IO(stored: { [self] in content.isEmpty ? nil : content }, fetch: { [self] in
                if fails { throw URLError(.notConnectedToInternet) }
                let read = content
                meanwhile?()
                meanwhile = nil
                return read
            }, put: { [self] in content = $0; puts += 1 }, now: { now })
        }

        var list: SavedVideoList? { SavedVideoList(content: content) }
    }

    func testSavingAndRemoving() async {
        let server = Server()
        let store = SavedVideos(io: server.io())
        var outcome = await store.set(true, postID: 7, published: "2026-10-15T13:31:08Z")
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(server.list?.entries, [7: Entry(saved: true, ts: 1_000_000, published: "2026-10-15T13:31:08Z")])
        // Saved once more: nothing to write.
        _ = await store.set(true, postID: 7, published: "2026-10-15T13:31:08Z")
        XCTAssertEqual(server.puts, 1)
        // The same clock: the removal is still the newer change, and it stays in the list.
        outcome = await store.set(false, postID: 7, published: "2026-10-15T13:31:08Z")
        XCTAssertEqual(outcome, .done)
        XCTAssertEqual(server.list?.entries[7]?.saved, false)
        XCTAssertEqual(server.list?.entries[7]?.ts, 1_000_001)
        XCTAssertFalse(store.list.isSaved(7))
    }

    func testAChangeKeepsWhatAnotherDeviceSaved() async {
        let server = Server()
        let phone = SavedVideos(io: server.io())
        await phone.load()
        _ = await SavedVideos(io: server.io()).set(true, postID: 1, published: "2026-10-01T06:00:00Z")
        // This device has not heard of 1 yet.
        _ = await phone.set(true, postID: 2, published: "2026-10-02T06:00:00Z")
        XCTAssertEqual(server.list?.entries.mapValues(\.saved), [1: true, 2: true])
    }

    /// Both read before either wrote: the first one's entry is lost on the server, and comes back
    /// once its device sees the synced list.
    func testAnEntryLostBetweenReadAndWriteComesBack() async {
        let server = Server()
        let phone = SavedVideos(io: server.io())
        _ = await phone.set(true, postID: 1, published: "2026-10-01T06:00:00Z")
        // The web read before that and writes after it.
        server.content = SavedVideoList([2: Entry(saved: true, ts: 5)]).content(base: [:])
        await phone.load()
        XCTAssertEqual(server.list?.entries.mapValues(\.saved), [1: true, 2: true])
        XCTAssertEqual(phone.list.saved.map(\.postID), [1, 2])
        // All there: a look writes nothing.
        let puts = server.puts
        await phone.load()
        XCTAssertEqual(server.puts, puts)
    }

    func testANewerRemovalElsewhereIsNotUndone() async {
        let server = Server()
        let phone = SavedVideos(io: server.io())
        _ = await phone.set(true, postID: 1, published: "2026-10-01T06:00:00Z")
        server.content = SavedVideoList([1: Entry(saved: false, ts: 2_000_000)]).content(base: [:])
        await phone.load()
        XCTAssertFalse(phone.list.isSaved(1))
        XCTAssertEqual(server.list?.entries[1]?.saved, false)
        XCTAssertEqual(server.puts, 1)
    }

    func testAFailedSaveIsTakenBack() async {
        let server = Server()
        server.fails = true
        let store = SavedVideos(io: server.io())
        let outcome = await store.set(true, postID: 1, published: "2026-10-01T06:00:00Z")
        XCTAssertEqual(outcome, .failed)
        XCTAssertFalse(store.list.isSaved(1))
        XCTAssertEqual(server.puts, 0)
    }

    func testALaterVersionIsNeverWrittenOver() async {
        let server = Server()
        server.content = ["version": 2, "videos": ["1": "?"]]
        let store = SavedVideos(io: server.io())
        await store.load()
        XCTAssertTrue(store.list.saved.isEmpty)
        let outcome = await store.set(true, postID: 1, published: "2026-10-01T06:00:00Z")
        XCTAssertEqual(outcome, .failed)
        XCTAssertEqual(server.puts, 0)
    }

    func testThe301stIsRefused() async {
        let server = Server()
        server.content = SavedVideoList(Dictionary(uniqueKeysWithValues: (1...300).map { ($0, Entry(saved: true, ts: Int64($0))) })).content(base: [:])
        let store = SavedVideos(io: server.io())
        await store.load()
        let outcome = await store.set(true, postID: 999, published: "2026-10-01T06:00:00Z")
        XCTAssertEqual(outcome, .full)
        XCTAssertEqual(server.puts, 0)
        XCTAssertEqual(store.list.saved.count, 300)
    }

    // MARK: Behind the loaded pages

    /// 200 episodes, one a day, 60 a page, `before` exclusive as on the route.
    private final class Pages: EpisodesSource, @unchecked Sendable {
        nonisolated(unsafe) var asked: [String?] = []
        nonisolated(unsafe) var fails = false
        let episodes: [Episode]

        init(without missing: Set<Int> = []) throws {
            let start = Date(timeIntervalSince1970: 1_790_000_000)
            let rows = (0..<200).filter { !missing.contains(1000 - $0) }.map { day in
                let time = start.addingTimeInterval(Double(-day) * 86400).formatted(.iso8601)
                return #"{"post_id":\#(1000 - day),"number":null,"title":"T","published":"\#(time)","duration_s":null,"video_id":"v\#(day)","poster":null,"link":null,"notes_html":null,"manifest":null,"files":[],"captions":[]}"#
            }
            episodes = try JSONDecoder().decode([Episode].self, from: Data("[\(rows.joined(separator: ","))]".utf8))
        }

        static func time(_ postID: Int) -> String {
            Date(timeIntervalSince1970: 1_790_000_000).addingTimeInterval(Double(postID - 1000) * 86400).formatted(.iso8601)
        }

        func page(before: String?) async throws -> EpisodesPage {
            asked.append(before)
            if fails { throw EpisodesError.failed }
            let rest = episodes.filter { before == nil || $0.published < before! }
            let page = Array(rest.prefix(60))
            return EpisodesPage(total: episodes.count, next: rest.count > 60 ? page.last?.published : nil, episodes: page)
        }
    }

    func testSavedEpisodesFarBackAreFoundWithFewRequests() async throws {
        let source = try Pages(without: [850])
        let model = EpisodesModel(source: source)
        await model.load()
        XCTAssertNil(model.episode(postID: 870))
        let loaded = model.episodes.count, before = source.asked.count
        // On the first page; two close together; deleted; the very last; without a time.
        let saved: [(postID: Int, published: String?)] = [(999, Pages.time(999)), (870, Pages.time(870)), (860, Pages.time(860)),
                                                          (850, Pages.time(850)), (801, Pages.time(801)), (700, nil)]
        let found = await model.locate(saved)
        XCTAssertTrue(found)
        XCTAssertEqual(saved.map { model.episode(postID: $0.postID) != nil }, [true, true, true, false, true, false])
        XCTAssertEqual(source.asked.count - before, 2, "\(source.asked)")
        XCTAssertEqual(model.episodes.count, loaded, "the lists got episodes with a gap before them")
        // Known now, the deleted one too: no request.
        _ = await model.locate(saved)
        XCTAssertEqual(source.asked.count - before, 2)
    }

    func testAFailedLookSaysSoAndLooksAgain() async throws {
        let source = try Pages()
        let model = EpisodesModel(source: source)
        source.fails = true
        let first = await model.locate([(850, Pages.time(850))])
        XCTAssertFalse(first)
        source.fails = false
        let second = await model.locate([(850, Pages.time(850))])
        XCTAssertTrue(second)
        XCTAssertNotNil(model.episode(postID: 850))
    }

    func testASecondAfter() {
        XCTAssertEqual(EpisodesModel.aSecondAfter("2026-12-31T23:59:59Z"), "2027-01-01T00:00:00Z")
        XCTAssertNil(EpisodesModel.aSecondAfter("gestern"))
    }
}
