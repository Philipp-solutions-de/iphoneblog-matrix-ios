import XCTest

/// #one's start screen, draft B (Thorsten, 2026-11-20): the cover flow's episode states, the room
/// and Threads rows, Videos, the episode page and its player, and progress kept after a
/// relaunch; screenshots in light and dark. Episodes come from the bundled fixture; with
/// IPHONEBLOG_EPISODES_LOCAL_VIDEO=1 they play the bundled sample.
final class OneHubUITests: XCTestCase {
    private let newest = "iphoneblog_one_527_kalenderwochen"

    override func setUp() {
        continueAfterFailure = false
    }

    /// A room tile's menu marks the room "ungelesen" (#415): a dot on the tile, "neu"
    /// for VoiceOver (C40, C52). Opening the room takes the mark away again.
    func testRoomTileMarksUnreadAndOpeningClearsIt() throws {
        // A room of its own, with nothing new in it: a tile with news offers no mark, and opening
        // Allgemein does not take its mark away while threads of other tests have news (C12).
        let me = try TestServer.signIn(1)
        addTeardownBlock { me.signOut() }
        let stamp = Int(Date().timeIntervalSince1970), name = "Merken \(stamp)"
        let space = try me.resolve(env["IPHONEBLOG_ONE_ALIAS"] ?? "#one:localhost")
        let id = try me.createRoom(name)
        try me.addChild(id, toSpace: space, order: "c\(stamp)")
        addTeardownBlock { try? me.removeChild(id, fromSpace: space) }
        try me.send("Hallo", in: id)
        let app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1"])
        let tile = app.buttons["one.room.\(name)"]
        XCTAssertTrue(reveal(tile, in: app, timeout: 120), "no tile for the room")
        let marked = NSPredicate(format: "label == %@", "#\(name), neu")
        expectation(for: NSPredicate(format: "label == %@", "#\(name)"), evaluatedWith: tile)
        waitForExpectations(timeout: 30)

        tile.press(forDuration: 1.2)
        let mark = app.buttons["Als ungelesen markieren"]
        XCTAssertTrue(mark.waitForExistence(timeout: 10), "the tile's menu has no Als ungelesen markieren")
        mark.tap()
        expectation(for: marked, evaluatedWith: tile)
        waitForExpectations(timeout: 30)
        save(app, "one-room-marked")

        tile.tap()
        XCTAssertTrue(app.textViews["Nachricht an #\(name)"].waitForExistence(timeout: 60), "no room")
        sleep(2)
        app.tabBars.buttons["one"].tap()
        XCTAssertTrue(tile.waitForExistence(timeout: 10))
        expectation(for: NSPredicate(format: "label == %@", "#\(name)"), evaluatedWith: tile)
        waitForExpectations(timeout: 30)
    }

    /// Saves the screen and counts teal above the tab bar: hue 165–195°, clearly coloured.
    /// Pictures in messages are left out: their colours are the sender's, not the app's, and
    /// the room holds what earlier tests sent (a GIF with a cyan frame; 2026-11-25, shard 4).
    /// The room tiles sit under the cover flow, Weiterschauen (#398) and the push notice: below
    /// the screen, and out of the tree until scrolled to.
    private func reveal(_ element: XCUIElement, in app: XCUIApplication, timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.waitForExistence(timeout: 5) { return true }
            app.swipeUp()
        }
        return element.exists
    }

    /// A room tile marks a new message and opens Chat on that room; the Threads tile
    /// opens the Threads list. The tiles show no message line (Thorsten, 2026-12-02).
    func testRoomsAndThreadsRows() throws {
        let other = try TestServer.signIn(2)
        addTeardownBlock { other.signOut() }
        let room = try XCTUnwrap(env["IPHONEBLOG_TEST_CHANNEL_ROOM"])
        let text = "Raumliste \(Int(Date().timeIntervalSince1970))"
        try other.send(text, in: room)

        let app = try launch([:])
        let row = app.buttons["one.room.Allgemein"]
        XCTAssertTrue(reveal(row, in: app, timeout: 120), "no Allgemein tile")
        let deadline = Date().addingTimeInterval(30)
        while row.label == "#Allgemein", Date() < deadline { sleep(1) }
        XCTAssertTrue(row.label.contains("neu") || row.label.contains("Erwähnung"), "the tile does not mark the new message: \(row.label)")
        row.tap()
        XCTAssertTrue(app.textViews["Nachricht an #Allgemein"].waitForExistence(timeout: 60), "the row does not open Allgemein")
        app.tabBars.buttons["one"].tap() // a room has no navigation bar (2026-12-07)
        XCTAssertTrue(row.waitForExistence(timeout: 10), "back does not return to #one")

        // The Threads tile, which the shard's thread tests put on the hub. Its check skipped itself
        // when the tile was missing, and looked for the list's filter, which design A2 removed
        // (ios#405): now the list's title.
        let threads = app.buttons["one.threads"]
        XCTAssertTrue(threads.waitForExistence(timeout: 30), "no Threads tile on the hub")
        threads.tap()
        XCTAssertTrue(app.navigationBars["Threads"].waitForExistence(timeout: 10), "the Threads tile does not open the list")
    }

    func testVideosListsEveryEpisodeWithItsState() throws {
        let app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_PLAYBACK_SEED": "\(newest)=372/1532;gw-213-kurzbefehle=1000/1000"])
        let all = app.buttons["one.videos.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 120))
        all.tap()
        // No subtitle under the title (2026-12-06); the list opens on Video and says so (2026-12-08).
        XCTAssertTrue(app.staticTexts["videos.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["videos.title"].label, "#one")
        XCTAssertFalse(app.staticTexts["videos.subtitle"].exists, "a subtitle under the title")
        let rows = app.buttons.matching(identifier: "videos.row")
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 10), "fewer than three rows")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Folge 527") && rows.element(boundBy: 0).label.contains("Weiter ab 6:12"),
                      rows.element(boundBy: 0).label)
        XCTAssertTrue(rows.element(boundBy: 1).label.contains("Gesehen"), rows.element(boundBy: 1).label)
        XCTAssertTrue(rows.element(boundBy: 2).label.contains("Folge 525"), rows.element(boundBy: 2).label)
        save(app, "videos")
        rows.element(boundBy: 2).tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10))
        XCTAssertEqual(app.staticTexts["episode.title"].label, "Live vom Apple-Event")
    }

    /// The video page's comments open in a sheet right under the video, which plays on above it
    /// (2026-12-09). Its top edge covered the video's bottom edge with the controls (ios#454):
    /// the sheet's height was worked out from the screen, not from where the video is.
    func testCommentsSheetLeavesTheVideoClear() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        first.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "no episode page")
        app.checkCommentsSheetClearsTheVideo(shot: "episode-comments-sheet")
        app.swipeDownTheVideo()
    }

    /// "Gespeichert" (hub#153): empty with one line; a long press on a row and the player's bookmark
    /// save, last saved first; the account keeps it, another device's save shows, one that no longer
    /// exists is left out and stays stored, and the bookmark removes again. Light and dark, iPhone and
    /// iPad (there from the Mediathek).
    func testAVideoSavedForLater() throws {
        let type = "de.iphoneblog.saved_videos"
        let me = try TestServer.signIn(1)
        defer { me.signOut() }
        try me.setAccountData(type, ["version": 1, "videos": [String: Any]()])
        XCUIDevice.shared.orientation = .portrait
        let app = try launchVideos("light")
        let rows = app.buttons.matching(identifier: "videos.row")
        let filter = app.segmentedControls["videos.filter"]
        filter.buttons["Gespeichert"].tap()
        XCTAssertTrue(app.staticTexts["videos.empty"].waitForExistence(timeout: 5), "no empty state")
        XCTAssertEqual(app.staticTexts["videos.empty"].label, "Speichere Videos mit dem Lesezeichen.")
        save(app, "saved-empty")

        // A long press on Folge 525.
        filter.buttons["Video"].tap()
        let row = rows.matching(NSPredicate(format: "label CONTAINS 'Folge 525'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.press(forDuration: 1.2)
        let keep = app.buttons["Für später speichern"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5), "no save in the row's menu")
        save(app, "saved-menu")
        keep.tap()
        XCTAssertTrue(waitForLabel(row, "Gespeichert"), "the row does not say it is saved: \(row.label)")

        // The bookmark in the podcast's player.
        filter.buttons["Wochenrückblick"].tap()
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 5))
        rows.firstMatch.tap()
        let bookmark = app.buttons["episode.save"]
        XCTAssertTrue(bookmark.waitForExistence(timeout: 10), "no bookmark in the player")
        XCTAssertEqual(bookmark.label, "Für später speichern")
        XCTAssertGreaterThanOrEqual(min(bookmark.frame.width, bookmark.frame.height), 44)
        bookmark.tap()
        XCTAssertTrue(waitForLabel(bookmark, "Aus Gespeichert entfernen"), bookmark.label)
        save(app, "saved-podcast-player")
        app.buttons["episode.close"].tap()

        // Last saved first, and on the server.
        filter.buttons["Gespeichert"].tap()
        XCTAssertTrue(rows.element(boundBy: 1).waitForExistence(timeout: 10), "not both saved ones")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Podcast") && rows.element(boundBy: 1).label.contains("Folge 525"),
                      "\(rows.allElementsBoundByIndex.map(\.label))")
        var videos = try XCTUnwrap(stored(me, type) { $0.count == 2 }, "the account does not have both")
        XCTAssertEqual(videos["90876"]?["published"] as? String, "2026-11-03T18:30:00Z")

        // Another device saves Folge 527 and a post that no longer exists.
        let now = Int(Date().timeIntervalSince1970 * 1000)
        videos["91234"] = ["saved": true, "ts": now + 1000, "published": "2026-11-17T06:00:00Z"]
        videos["12345"] = ["saved": true, "ts": now + 2000, "published": "2026-11-01T06:00:00Z"]
        try me.setAccountData(type, ["version": 1, "videos": videos])
        XCTAssertTrue(rows.element(boundBy: 2).waitForExistence(timeout: 30), "the other device's save does not show")
        XCTAssertTrue(rows.element(boundBy: 0).label.contains("Folge 527"), rows.element(boundBy: 0).label)
        XCTAssertEqual(rows.count, 3)
        save(app, "saved-list")

        // Removed with the video player's bookmark.
        rows.element(boundBy: 0).tap()
        XCTAssertTrue(waitForLabel(bookmark, "Aus Gespeichert entfernen"), "the video's page does not say it is saved")
        save(app, "saved-video-player")
        bookmark.tap()
        XCTAssertTrue(waitForLabel(bookmark, "Für später speichern"), bookmark.label)
        app.swipeDownTheVideo()
        let gone = rows.matching(NSPredicate(format: "label CONTAINS 'Folge 527'")).firstMatch
        XCTAssertTrue(gone.waitForNonExistence(timeout: 10), "the removed one is still listed")
        videos = try XCTUnwrap(stored(me, type) { $0["91234"]?["saved"] as? Bool == false }, "the account does not know of the removal")
        XCTAssertEqual(videos["12345"]?["saved"] as? Bool, true, "the entry without an episode was dropped")
        app.terminate()

        // Kept over a new start, in dark.
        let dark = try launchVideos("dark")
        dark.segmentedControls["videos.filter"].buttons["Gespeichert"].tap()
        let kept = dark.buttons.matching(identifier: "videos.row")
        XCTAssertTrue(kept.element(boundBy: 1).waitForExistence(timeout: 20), "the list is gone after a new start")
        save(dark, "saved-list-dark")
        kept.element(boundBy: 1).tap()
        XCTAssertTrue(waitForLabel(dark.buttons["episode.save"], "Aus Gespeichert entfernen"), "the video's page does not say it is saved")
        save(dark, "saved-video-player-dark")
    }

    /// The app on Videos, from the hub or, on the iPad, from the Mediathek's shelf.
    private func launchVideos(_ appearance: String) throws -> XCUIApplication {
        let pad = UIDevice.current.userInterfaceIdiom == .pad
        let app = try launch(["IPHONEBLOG_EPISODES_PODCAST": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1", "IPHONEBLOG_PLAYBACK_RESET": "1",
                              "IPHONEBLOG_START_TAB": pad ? "mediathek" : "chat", "IPHONEBLOG_APPEARANCE": appearance],
                             arguments: TestApp.german + ["-pushPrimerShown", "YES"])
        let all = app.buttons[pad ? "mediathek.videos.all" : "one.videos.all"]
        XCTAssertTrue(all.waitForExistence(timeout: 120))
        // The Mediathek still moves while its shelves load: a tap on the button's old place opened
        // the video that had moved there (iPad, 2026-12-22).
        var frame = CGRect.null
        for _ in 0..<20 where frame != all.frame { frame = all.frame; sleep(1) }
        all.tap()
        XCTAssertTrue(app.buttons.matching(identifier: "videos.row").firstMatch.waitForExistence(timeout: 20), "no list")
        return app
    }

    private func waitForLabel(_ element: XCUIElement, _ text: String) -> Bool {
        let holds = expectation(for: NSPredicate(format: "label CONTAINS %@", text), evaluatedWith: element)
        return XCTWaiter.wait(for: [holds], timeout: 10) == .completed
    }

    /// The account's saved videos once they are as asked for, or nil after 20 seconds.
    private func stored(_ user: TestServer, _ type: String, _ done: ([String: [String: Any]]) -> Bool) throws -> [String: [String: Any]]? {
        for _ in 0..<20 {
            if let videos = try user.accountData(type)?["videos"] as? [String: [String: Any]], done(videos) { return videos }
            sleep(1)
        }
        return nil
    }

    /// A "Kalenderwochen" podcast in the cover flow (Thorsten, 2026-12-04: "Yes" to audio): its
    /// card says "Podcast" (to VoiceOver), its page its week, and while it plays its poster stands
    /// in the player.
    func testAPodcastCardPlaysWithItsPoster() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_PODCAST": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        XCTAssertTrue(first.label.contains("Podcast · KW 49") && first.label.contains("von Vision Pro bis Weihnachtsbaum"), "the front card: \(first.label)")
        save(app, "podcast-card")
        first.tap()
        let title = app.staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no episode page")
        XCTAssertEqual(title.label, "von Vision Pro bis Weihnachtsbaum")
        // The podcast page (AudioEpisodePage, 2026-12-06) names its week in small capitals over
        // the title: "KW 49", without "Podcast" since #265.
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH[c] %@", "KW 49")).firstMatch.exists,
                      "the page does not say KW 49")
        // Its cover stands on the page itself; the play button turns to pause while it plays.
        let play = app.buttons["episode.play"]
        // The page plays as it opens (docs/players.md): no tap.
        XCTAssertTrue(XCTWaiter.wait(for: [expectation(for: NSPredicate(format: "label == 'Pause'"), evaluatedWith: play)], timeout: 15) == .completed,
                      "the podcast does not play: \(play.label)")
        save(app, "podcast-playing")
    }

    /// The page: title, notes, the poster with play; playing shows the drawn captions; leaving
    /// and coming back after a relaunch reads "Weiter ab".
    func testEpisodePagePlaysWithCaptionsAndKeepsProgress() throws {
        // The long sample (3:20): on a slow CI Mac the 40 s one ended before the test paused it, so
        // the row read "Gesehen" and the player offered the next episode (#505).
        // The controls stay once shown (BrandVideoPlayer.scheduleHide). They hide after 3 s else, and
        // on CI 3.7 to 3.9 s passed between the tap that brings them back and the tap on CC, which
        // then only brought them back again: "no caption over the picture" (2026-12-23, #505).
        var app = try launch(["IPHONEBLOG_PLAYBACK_RESET": "1", "IPHONEBLOG_EPISODES_LOCAL_VIDEO": "long",
                              "IPHONEBLOG_KEEP_VIDEO_CONTROLS": "1"])
        let first = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 120))
        first.tap()
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "no episode page")
        XCTAssertEqual(app.staticTexts["episode.title"].label, "Fokus-Modi, die wirklich helfen")
        save(app, "episode-poster")
        // The notes sit in the description box; "…mehr" opens them whole in a sheet (2026-12-09).
        let box = app.buttons["episode.description"]
        XCTAssertTrue(box.exists, "no description box")
        box.tap()
        let notes = app.staticTexts["episode.notes"]
        XCTAssertTrue(notes.waitForExistence(timeout: 5), "the description sheet did not open")
        XCTAssertTrue(notes.label.contains("Fokus-Modi") && notes.label.contains("• Schlafen"), "notes: \(notes.label)")
        XCTAssertFalse(notes.label.contains("<p>"), "HTML tags in the notes")
        save(app, "episode-notes-sheet")
        app.buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(notes.waitForNonExistence(timeout: 5), "the sheet stayed")

        // The page plays as it opens (2026-12-09): no play button to tap. The picture is the
        // 16:9 box above the title.
        let width = app.windows.firstMatch.frame.width
        let titleTop = app.staticTexts["episode.title"].frame.minY
        let picture = CGRect(x: 0, y: titleTop - 12 - width * 9 / 16, width: width, height: width * 9 / 16)
        let caption = app.staticTexts["player.caption"]
        // The player hides its controls 3 s into playback (BrandVideoPlayer.scheduleHide); a tap
        // on the picture brings them back, as a user does. Without it, CC was gone by the time
        // the 4 s check below ended, and the test failed whenever playback started quickly.
        // The tap goes to the picture's left edge, not its middle: play/pause sits in the middle,
        // and when the controls were still there (fading out as the check ran) a tap there paused
        // the video, which then stayed in the first cue (nightly full runs, 2026-12-07).
        // The small CC switch top right (2026-12-09).
        let cc = app.buttons["player.captions"]
        let pictureEdge = CGVector(dx: picture.minX + picture.width * 0.08, dy: picture.midY)
        func tapCC() {
            // A tap on the picture toggles the controls (BrandVideoPlayer.toggleControls), so it
            // goes only to a picture whose controls are hidden. While the CC switch exists the
            // tap goes to its place, hittable or not: a hittable check that failed during the
            // controls' fade sent the next tap to the picture, which hid them, and three such
            // rounds failed v1.0.0-rc12. If they hid between the check and the tap, that tap
            // lands on the picture and shows them; setCaptions checks and taps again.
            // Each round's outcome goes into the failure message (#505).
            var rounds: [String] = []
            for round in 1...4 {
                if cc.waitForExistence(timeout: 0.5) {
                    let frame = cc.frame
                    app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: frame.midX, dy: frame.midY)).tap()
                    return
                }
                app.coordinate(withNormalizedOffset: .zero).withOffset(pictureEdge).tap()
                rounds.append("\(round): \(cc.waitForExistence(timeout: 2) ? "controls" : "no controls")")
            }
            // **What lay on the picture, in the failure message itself** (#505). On the CI Macs no
            // player control came back after these taps while every local run passed, and in the
            // nightly of 2026-12-20 neither `episode.play` nor any `player.*` button was in the
            // tree: the video had started and its controls were hidden. A 0.6 s press on the
            // picture brings them back as a tap does (checked locally, 2026-12-21), so a slow tap
            // under load is not the cause. The message names every element under the tap point
            // and every button; `scripts/build.sh` shows only error lines in the job log, so a
            // `print` there never reached it. The screenshot and the hierarchy stay attached.
            let shot = XCTAttachment(screenshot: app.screenshot())
            shot.name = "no-cc-switch"
            shot.lifetime = .keepAlways
            add(shot)
            let hierarchy = XCTAttachment(string: app.debugDescription)
            hierarchy.name = "no-cc-switch-hierarchy"
            hierarchy.lifetime = .keepAlways
            add(hierarchy)
            let point = app.coordinate(withNormalizedOffset: .zero).withOffset(pictureEdge).screenPoint
            let seen = elements(in: app, at: point)
            XCTFail("no CC switch after 4 rounds of taps on the picture: rounds=\(rounds) tap=\(point) picture=\(picture.integral) "
                    + "under the tap=\(seen.under) buttons=\(seen.buttons)")
        }
        // The controls hide 3 s after the last touch. When CC still existed as the check ran but
        // was gone when the tap arrived, the tap went to the picture and only toggled the
        // controls; the captions stayed (v1.0.0-rc7, mac-studio, both tries: "UT does not hide
        // the captions"). So each CC tap checks its result and taps again if it missed.
        func setCaptions(_ on: Bool, timeout: TimeInterval = 5) -> Bool {
            for _ in 0..<3 {
                tapCC()
                if (on ? caption.waitForExistence(timeout: timeout) : caption.waitForNonExistence(timeout: timeout)) { return true }
            }
            return false
        }
        // Captions are off until CC turns them on (Thorsten, 2026-12-06); while it plays, CC
        // sits in the player's controls.
        XCTAssertFalse(caption.waitForExistence(timeout: 4), "captions over the picture although off")
        XCTAssertTrue(setCaptions(true, timeout: 10), "no caption over the picture")
        // No ±10 s buttons beside play (Thorsten, 2026-12-07, #219): a double tap on either half
        // jumps 10 s, and VoiceOver's swipe on the bar does the same.
        XCTAssertFalse(app.buttons["player.back"].exists || app.buttons["player.forward"].exists, "±10 s buttons in the video player")
        // Any cue of the fixture (App/Resources/Fixtures/sample-captions.de.vtt: 0–4 s, 4–9 s,
        // 9 s to the end): after the 4 s check above and the tap that brings CC back, playback can be in
        // the third cue already (v1.0.0-rc3, both tries). The check is that the file's captions
        // show, not which one.
        let cues = ["Gewusst wie", "Fokus-Modi", "Untertitel aus der Datei"]
        XCTAssertTrue(cues.contains { caption.label.contains($0) }, "not a cue of the caption file: \(caption.label)")
        XCTAssertTrue(setCaptions(false), "UT does not hide the captions")
        XCTAssertTrue(setCaptions(true), "UT does not show the captions again")
        // "Weiter ab" needs 5 s played (PlaybackProgress.startSeconds). A fixed sleep was not
        // enough on a slow runner (v1.0.0-rc4, mbp-2: still in the first cue when the test went
        // back). The third cue starts at 9 s, so once it shows, playback is past 5 s.
        // Paused, the player always shows its controls; play/pause then reads "Abspielen".
        let playPause = app.buttons["player.playPause"]
        XCTAssertFalse(playPause.exists && playPause.label == "Abspielen", "the video stopped playing")
        let third = NSPredicate(format: "label CONTAINS %@", "Untertitel aus der Datei")
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: third, object: caption)], timeout: 40), .completed,
                       "playback did not reach 9 s: \(caption.label)")
        save(app, "episode-playing")
        // Paused before it goes down, so the row's place is the one it stopped at. Paused, the
        // player keeps its controls; play/pause reads "Abspielen". The controls hide 3 s after a
        // tap: the button's label and place come from one snapshot, as it could go away between
        // two questions, and a tap that comes too late only brings the controls back (#505).
        for _ in 0..<5 {
            if !playPause.exists {
                app.coordinate(withNormalizedOffset: .zero).withOffset(pictureEdge).tap()
                _ = playPause.waitForExistence(timeout: 2)
            }
            guard playPause.exists, let button = try? playPause.snapshot() else { continue }
            if button.label == "Abspielen" { break }
            app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: button.frame.midX, dy: button.frame.midY)).tap()
            if playPause.wait(for: \.label, toEqual: "Abspielen", timeout: 2) { break }
        }
        XCTAssertTrue(playPause.exists && playPause.label == "Abspielen", "the video did not pause")
        app.swipeDownTheVideo()
        // On in the mini player under the hub, as YouTube does.
        XCTAssertTrue(app.descendants(matching: .any)["miniplayer"].waitForExistence(timeout: 10), "no mini player after the swipe down")
        app.buttons["miniplayer.close"].tap()
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        // At 0:… or, on a slow Mac, past the first minute: what counts is that the place is kept.
        let place = try XCTUnwrap(first.label.firstMatch(of: /Weiter ab \d:\d\d/)?.output, "no place kept: \(first.label)")
        app.terminate()

        // A relaunch keeps where it stopped.
        app = try launch(["IPHONEBLOG_EPISODES_LOCAL_VIDEO": "long"])
        let again = app.buttons.matching(identifier: "one.episode").firstMatch
        XCTAssertTrue(again.waitForExistence(timeout: 120))
        XCTAssertTrue(again.label.contains(place), "progress lost after relaunch: \(again.label)")
        again.tap()
        // The page plays on from there at once.
        XCTAssertTrue(app.staticTexts["episode.title"].waitForExistence(timeout: 10), "no episode page after relaunch")
    }

    // MARK: - Helpers

    /// No network (phlp, #bugs 2026-12-05): a banner above the tab bar says so, and the videos'
    /// notice names the network instead of "ließen sich nicht laden".
    func testNoNetworkIsSaidPlainly() throws {
        let app = try launch(["IPHONEBLOG_EPISODES_FIXTURE": "0", "IPHONEBLOG_EPISODES_FAIL": "offline",
                              "IPHONEBLOG_CONNECTION": "offline"])
        let banner = app.descendants(matching: .any)["connection.banner"]
        XCTAssertTrue(banner.waitForExistence(timeout: 120), "no connection banner")
        XCTAssertTrue(app.staticTexts["Keine Verbindung"].exists, "the banner does not say Keine Verbindung")
        let notice = app.descendants(matching: .any)["one.videos.notice"]
        XCTAssertTrue(notice.waitForExistence(timeout: 30), "no notice where the cover flow would be")
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Keine Verbindung.")).firstMatch.exists,
                      "the videos' notice does not name the network")
        save(app, "one-offline")
    }

    private func launch(_ extra: [String: String], arguments: [String] = TestApp.german) throws -> XCUIApplication {
        guard let server = env["IPHONEBLOG_TEST_HOMESERVER"], !server.isEmpty else { throw XCTSkip("no test homeserver configured") }
        let app = TestApp.launch([
            "IPHONEBLOG_START_TAB": "chat", "IPHONEBLOG_START_HUB": "1",
            "IPHONEBLOG_EPISODES_FIXTURE": "1",
            // The click's sound in the simulator, for a local run that tests its engine
            // (TEST_RUNNER_IPHONEBLOG_CLICK_SOUND=1); off in CI.
            "IPHONEBLOG_CLICK_SOUND": env["IPHONEBLOG_CLICK_SOUND"] ?? "",
        ].merging(extra) { _, new in new }, arguments: arguments)
        return app
    }

    /// From one snapshot of the tree, so a page that changes meanwhile cannot fail the query
    /// (resolving buttons one by one did: "No matches found for Element at index 19"):
    /// every element whose frame holds `point`, outermost first, as "type id 'label' frame",
    /// which is what a tap there could have landed on; and every button's identifier, or its
    /// label when it has none (#505).
    private func elements(in app: XCUIApplication, at point: CGPoint) -> (under: [String], buttons: [String]) {
        guard let root = try? app.snapshot() else { return (["no snapshot"], []) }
        let names: [XCUIElement.ElementType: String] = [.application: "app", .window: "window", .other: "other",
                                                      .button: "button", .staticText: "text", .image: "image",
                                                      .scrollView: "scroll", .cell: "cell", .switch: "switch"]
        var under: [String] = [], buttons: [String] = []
        func walk(_ node: XCUIElementSnapshot) {
            if node.elementType == .button { buttons.append(node.identifier.isEmpty ? "'\(node.label.prefix(20))'" : node.identifier) }
            if node.frame.contains(point) {
                under.append("\(names[node.elementType] ?? "type\(node.elementType.rawValue)") "
                             + "\(node.identifier.isEmpty ? "-" : node.identifier) '\(node.label.prefix(30))' \(node.frame.integral)")
            }
            node.children.forEach(walk)
        }
        walk(root)
        return (Array(under.suffix(25)), Array(buttons.prefix(40)))
    }

    private func save(_ app: XCUIApplication, _ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
}
