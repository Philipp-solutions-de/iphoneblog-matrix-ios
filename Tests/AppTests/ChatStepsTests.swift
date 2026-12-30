import XCTest
@testable import IBChatKit

/// Which step counts for a room and a thread (concept "Punkt, Zahl, Stumm", 2026-12-24).
final class ChatStepsTests: XCTestCase {
    private let room = "!one", root = "$a", other = "$b"
    private func step(_ settings: ChatSteps.Settings, _ root: String) -> ChatSteps.ThreadStep { settings.thread(roomID: room, root: root) }

    func testEverythingStartsOnNormal() {
        let settings = ChatSteps.Settings()
        XCTAssertEqual(settings.room(room), .normal)
        XCTAssertEqual(step(settings, root), .init(step: .normal, throughRoom: false))
        XCTAssertTrue(settings.reportsFollowed)
    }

    /// Following a room covers its own messages, not its threads.
    func testAFollowedRoomLeavesItsThreadsOnNormal() {
        var settings = ChatSteps.Settings()
        settings.setRoom(room, to: .followed)
        XCTAssertEqual(step(settings, root).step, .normal)
    }

    func testAMutedRoomMutesItsThreadsFollowedOnesToo() {
        var settings = ChatSteps.Settings()
        settings.setThread(roomID: room, root: root, to: .followed)
        settings.setRoom(room, to: .muted)
        XCTAssertEqual(step(settings, root), .init(step: .muted, throughRoom: true))
        XCTAssertEqual(step(settings, other), .init(step: .muted, throughRoom: true))
        XCTAssertEqual(settings.thread(roomID: "!two", root: root).step, .normal, "another room's thread")
    }

    func testAnotherStepLetsOneThreadBackIn() {
        for choice in [ChatStep.normal, .followed] {
            var settings = ChatSteps.Settings()
            settings.setRoom(room, to: .muted)
            settings.setThread(roomID: room, root: root, to: choice)
            XCTAssertEqual(step(settings, root), .init(step: choice, throughRoom: false))
            XCTAssertEqual(step(settings, other), .init(step: .muted, throughRoom: true))
        }
    }

    /// Stumm on a thread let back in sends it back to the room, its own step kept.
    func testStummInAMutedRoomGoesBackToTheRoom() {
        var settings = ChatSteps.Settings()
        settings.setRoom(room, to: .muted)
        settings.setThread(roomID: room, root: root, to: .followed)
        settings.setThread(roomID: room, root: root, to: .muted)
        XCTAssertEqual(step(settings, root), .init(step: .muted, throughRoom: true))
        settings.setRoom(room, to: .normal)
        XCTAssertEqual(step(settings, root), .init(step: .followed, throughRoom: false))
    }

    /// The room no longer muted: the threads are as they were, one muted by itself stays muted.
    func testUnmutingTheRoomBringsBackEachThreadsOwnStep() {
        var settings = ChatSteps.Settings()
        settings.setThread(roomID: room, root: root, to: .followed)
        settings.setThread(roomID: room, root: other, to: .muted)
        settings.setRoom(room, to: .muted)
        settings.setRoom(room, to: .normal)
        XCTAssertEqual(step(settings, root), .init(step: .followed, throughRoom: false))
        XCTAssertEqual(step(settings, other), .init(step: .muted, throughRoom: false))
    }

    /// Muting always wins over what was set before.
    func testMutingAgainTakesBackAThreadLetIn() {
        var settings = ChatSteps.Settings()
        settings.setRoom(room, to: .muted)
        settings.setThread(roomID: room, root: root, to: .followed)
        settings.setRoom(room, to: .normal)
        settings.setRoom(room, to: .muted)
        XCTAssertEqual(step(settings, root), .init(step: .muted, throughRoom: true))
    }

    /// Two rooms whose IDs start alike do not share what is let back in.
    func testARoomOnlyClearsItsOwnThreads() {
        var settings = ChatSteps.Settings(rooms: ["!one": .muted, "!one2": .muted])
        settings.setThread(roomID: "!one2", root: root, to: .normal)
        settings.setRoom("!one", to: .normal)
        XCTAssertEqual(settings.thread(roomID: "!one2", root: root).step, .normal)
    }

    /// "Threads" lists every thread of every room, except a muted room's (Thorsten, 2026-12-24).
    func testAMutedRoomsThreadsAreNotListedAMutedThreadIsFolded() {
        var settings = ChatSteps.Settings(threads: [ChatSteps.key("!two", root): .muted])
        settings.setRoom(room, to: .muted)
        settings.setThread(roomID: room, root: other, to: .normal)
        let own = settings.thread(roomID: "!two", root: root)
        XCTAssertEqual(step(settings, root).place(needsReader: false), .left)
        XCTAssertEqual(step(settings, other).place(needsReader: false), .listed, "let back in")
        XCTAssertEqual(own.place(needsReader: false), .folded)
        XCTAssertEqual(step(settings, root).place(needsReader: true), .listed, "someone means the reader")
        XCTAssertEqual(own.place(needsReader: true), .listed)
    }

    func testTheSwipeOffersTheOtherTwoSteps() {
        for step in ChatStep.allCases {
            XCTAssertEqual(Set(ChatStep.swipeOrder(from: step) + [step]), Set(ChatStep.allCases))
        }
        XCTAssertEqual(ChatStep.swipeOrder(from: .muted).first, .normal)
        XCTAssertEqual(ChatStep.swipeOrder(from: .normal).first, .muted)
    }

    func testVoiceOverSaysWhereTheSilenceComesFrom() {
        XCTAssertNil(ChatStepSign.spoken(.normal))
        XCTAssertNil(ChatStepSign.spoken(nil))
        XCTAssertEqual(ChatStepSign.spoken(.muted), "Stumm")
        XCTAssertEqual(ChatStepSign.spoken(.muted, throughRoom: true), "Stumm durch den Raum")
        XCTAssertEqual(ChatStepSign.spoken(.followed), "Du folgst")
    }

    /// Muting says so and "Rückgängig" goes back to the step before; every other choice is silent.
    @MainActor
    func testMutingCanBeTakenBack() {
        let notice = ChatStepNotice()
        var spoken: [String] = []
        notice.announce = { spoken.append($0) }
        let steps = ChatSteps(notice: notice)
        steps.settings = .init(rooms: [room: .followed])
        steps.actions = .init(setRoom: { id, step, _ in steps.settings?.setRoom(id, to: step) },
                              setThread: { id, root, step, _ in steps.settings?.setThread(roomID: id, root: root, to: step) },
                              setReportsFollowed: { _ in })
        steps.choose(.muted, roomID: room)
        XCTAssertEqual(steps.room(room), .muted)
        XCTAssertEqual(notice.current?.text, ChatStepNotice.roomText)
        XCTAssertEqual(spoken.count, 1)
        notice.undo()
        XCTAssertEqual(steps.room(room), .followed)
        XCTAssertNil(notice.current)

        steps.choose(.muted, roomID: room)
        steps.choose(.followed, roomID: room, root: root)
        XCTAssertNil(notice.current, "another choice takes the notice away")
        steps.choose(.muted, roomID: room, root: root)
        XCTAssertEqual(steps.thread(roomID: room, root: root), .init(step: .muted, throughRoom: true))
        notice.undo()
        XCTAssertEqual(steps.thread(roomID: room, root: root), .init(step: .followed, throughRoom: false))
        steps.choose(.normal, roomID: room, root: root)
        XCTAssertNil(notice.current)
    }

    /// Muting a thread takes its pin away, "Rückgängig" brings it back; in a muted room it stays.
    @MainActor
    func testMutingAThreadDropsItsPin() {
        let notice = ChatStepNotice()
        notice.announce = { _ in }
        let steps = ChatSteps(notice: notice)
        steps.settings = .init()
        steps.actions = .init(setRoom: { id, step, _ in steps.settings?.setRoom(id, to: step) },
                              setThread: { id, root, step, _ in steps.settings?.setThread(roomID: id, root: root, to: step) },
                              setReportsFollowed: { _ in })
        var pinned = true
        steps.dropPin = { _, _ in
            pinned = false
            return { pinned = true }
        }
        steps.choose(.muted, roomID: room, root: root)
        XCTAssertFalse(pinned)
        notice.undo()
        XCTAssertTrue(pinned)
        steps.choose(.muted, roomID: room)
        steps.choose(.normal, roomID: room, root: root)
        steps.choose(.muted, roomID: room, root: root)
        XCTAssertTrue(pinned)
    }

    @MainActor
    func testUnknownUntilTheSettingsAreRead() {
        let steps = ChatSteps()
        XCTAssertNil(steps.room(room))
        XCTAssertNil(steps.thread(roomID: room, root: root))
    }
}
