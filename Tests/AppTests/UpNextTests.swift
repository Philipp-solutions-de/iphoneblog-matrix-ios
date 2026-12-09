import XCTest
@testable import iphoneblog

/// "Als Nächstes" (2026-12-09): the following episode first, then the unwatched, videos only.
@MainActor
final class UpNextTests: XCTestCase {
    private func episodes() throws -> [Episode] {
        // Newest first, as the route sends them; 3 is a podcast.
        let items = (1...6).reversed().map { n in
            """
            {"post_id": \(n), "number": \(n), "title": "Folge \(n)", "published": "2026-11-0\(n)T10:00:00Z",
             "duration_s": 600, "video_id": \(n == 3 ? "null" : "\"v\(n)\""), "kind": "\(n == 3 ? "podcast" : "video")",
             "poster": null, "link": null, "files": []}
            """
        }
        return try JSONDecoder().decode([Episode].self, from: Data("[\(items.joined(separator: ","))]".utf8))
    }

    func testTheFollowingEpisodeComesFirstThenTheUnwatched() throws {
        let all = try episodes()
        let current = try XCTUnwrap(all.first { $0.number == 2 })
        let picked = UpNext.pick(after: current, in: all) { $0.number == 5 }
        XCTAssertEqual(picked.map(\.number), [4, 6, 1, 5], "next is 4 (3 is audio), then unwatched 6 and 1, watched 5 last")
    }

    func testTheNewestOffersTheOneBeforeIt() throws {
        let all = try episodes()
        let current = try XCTUnwrap(all.first { $0.number == 6 })
        XCTAssertEqual(UpNext.pick(after: current, in: all) { _ in false }.first?.number, 5)
    }

    func testAutoplayIsOnUntilTurnedOff() {
        UserDefaults.standard.removeObject(forKey: "player.autoplay")
        XCTAssertTrue(AutoplaySetting.isOn)
        AutoplaySetting.isOn = false
        XCTAssertFalse(AutoplaySetting.isOn)
        UserDefaults.standard.removeObject(forKey: "player.autoplay")
    }
}
