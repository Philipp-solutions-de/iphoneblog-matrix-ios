import XCTest
@testable import iphoneblog

/// A blog article's own video as an episode for the app's video page (ios#369): what the page's
/// play message carries becomes the file, the captions, the picture and the title.
@MainActor
final class ArticleVideoTests: XCTestCase {
    private let article = URL(string: "https://www.iphoneblog.de/2026/12/01/video-im-artikel/")!

    func testThePagesMessageBecomesAnArticleVideo() throws {
        let message: [String: Any] = [
            "video": true, "title": "Der Clip zum Artikel", "poster": "/bild.jpg",
            "duration": NSNumber(value: 40.2), "width": NSNumber(value: 1280), "height": NSNumber(value: 720),
            "tracks": [["src": "/clip.de.vtt", "lang": "DE", "label": "Deutsch"], ["src": "", "lang": "en"]],
        ]
        let video = try XCTUnwrap(BlogMedia.articleVideo(message, src: "/wp-content/uploads/clip.mp4", article: article))
        XCTAssertTrue(video.isArticleVideo)
        XCTAssertFalse(video.isAudio)
        XCTAssertEqual(video.title, "Der Clip zum Artikel")
        XCTAssertEqual(video.link, article)
        XCTAssertEqual(video.poster?.absoluteString, "https://www.iphoneblog.de/bild.jpg")
        XCTAssertEqual(video.durationS, 40)
        XCTAssertEqual(video.file(cellular: false)?.url.absoluteString, "https://www.iphoneblog.de/wp-content/uploads/clip.mp4")
        XCTAssertEqual(video.caption?.url.absoluteString, "https://www.iphoneblog.de/clip.de.vtt")
        XCTAssertEqual(video.caption?.lang, "de")
        XCTAssertNil(video.number)
        XCTAssertNil(video.notesHTML)
    }

    /// Opened from the front page's list, its comments are its own article's, not the list's.
    func testAVideoFromTheListBelongsToItsOwnArticle() throws {
        let list = try XCTUnwrap(URL(string: "https://www.iphoneblog.de/?app=1"))
        let own = "https://www.iphoneblog.de/2026/12/17/folge/?app=1"
        let video = try XCTUnwrap(BlogMedia.articleVideo(["video": true, "article": own], src: "https://cdn.example/a/clip.mp4", article: list))
        XCTAssertEqual(video.link?.absoluteString, own)
        // On the article's own page the headline is no link: the page's address stays.
        let single = try XCTUnwrap(BlogMedia.articleVideo(["video": true, "article": ""], src: "https://cdn.example/a/clip.mp4", article: article))
        XCTAssertEqual(single.link, article)
    }

    /// Its place stays on the device: the #one progress service never sees its key.
    func testItsPlaceIsNotSynced() throws {
        let video = try XCTUnwrap(BlogMedia.articleVideo(["video": true], src: "https://cdn.example/a/clip.mp4", article: article))
        XCTAssertTrue(video.videoID.hasPrefix("card-"))
        XCTAssertFalse(PlaybackProgress.syncs(video.videoID))
        XCTAssertEqual(video.title, "Video")
    }

    /// What the app cannot play stays in the page: a blob of an embed's player, a data URL.
    func testNoArticleVideoForABlobOrData() {
        XCTAssertNil(BlogMedia.articleVideo(["video": true], src: "blob:https://www.youtube.com/123", article: article))
        XCTAssertNil(BlogMedia.articleVideo(["video": true], src: "data:video/mp4;base64,AAAA", article: article))
        XCTAssertNil(BlogMedia.articleVideo(["video": true], src: "", article: article))
    }

    /// An article's video may start without the #one gate.
    func testAnArticleVideoMayStartWithoutTheGate() throws {
        let video = try XCTUnwrap(BlogMedia.articleVideo(["video": true], src: "https://cdn.example/a/clip.mp4", article: article))
        let player = EpisodePlayer(episode: video, progress: .shared)
        XCTAssertTrue(player.mayStart)
        player.stop()
    }
}
