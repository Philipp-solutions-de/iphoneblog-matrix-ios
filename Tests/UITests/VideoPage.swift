import XCTest

extension XCUIApplication {
    /// Leaves the video page as YouTube's is left (2026-12-09): a swipe down on the video, which
    /// sits at the top of the screen. A playing video goes on in the mini player.
    func swipeDownTheVideo() {
        let start = coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.16))
        start.press(forDuration: 0.05, thenDragTo: start.withOffset(CGVector(dx: 0, dy: 450)),
                    withVelocity: .fast, thenHoldForDuration: 0)
        // The page slides away before the tab beneath takes touches again.
        _ = staticTexts["episode.title"].waitForNonExistence(timeout: 5)
    }

    /// Opens the video page's comments and checks that the sheet stops under the video, not over
    /// its bottom edge and controls (ios#454), and not far below it. Closes the sheet again.
    /// The open sheet's screenshot is kept as `shot`, also when the check fails.
    func checkCommentsSheetClearsTheVideo(shot name: String, file: StaticString = #filePath, line: UInt = #line) {
        // The details start right under the player, the title 12 pt into them (EpisodePage):
        // the title's top less 12 is where the player ends. An element around the player itself
        // would hide its controls from the UI tests (the play/pause check failed).
        let title = staticTexts["episode.title"]
        XCTAssertTrue(title.waitForExistence(timeout: 10), "no episode page", file: file, line: line)
        let comments = buttons["episode.comments"]
        XCTAssertTrue(comments.waitForExistence(timeout: 10), "no comments box", file: file, line: line)
        comments.tap()
        let sheet = otherElements["episode.comments.sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5), "the comments sheet did not open", file: file, line: line)
        // The sheet has settled once its frame stops moving.
        var top = sheet.frame.minY
        for _ in 0..<10 {
            usleep(300_000)
            let now = sheet.frame.minY
            if abs(now - top) < 0.5 { break }
            top = now
        }
        let videoBottom = title.frame.minY - 12, page = sheet.frame
        XCTContext.runActivity(named: name) { activity in
            let shot = XCTAttachment(screenshot: screenshot())
            shot.name = name
            shot.lifetime = .keepAlways
            activity.add(shot)
        }
        let frames = "video bottom \(videoBottom), sheet \(page.integral), window \(windows.firstMatch.frame.integral)"
        print("ios454: \(frames)")
        XCTAssertGreaterThan(videoBottom, 150, "no video above the details: \(frames)", file: file, line: line)
        XCTAssertLessThanOrEqual(videoBottom, page.minY + 0.5, "the sheet covers the video's bottom edge: \(frames)", file: file, line: line)
        XCTAssertLessThanOrEqual(page.minY - videoBottom, 24, "the sheet stops far below the video: \(frames)", file: file, line: line)
        buttons["Schließen"].firstMatch.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 5), "the sheet stayed", file: file, line: line)
    }
}
