import MatrixRustSDK
import XCTest
@testable import iphoneblog

/// "No" about #one only from the server's answer (ios#572): a failed or missing answer keeps
/// what was known, and an unknown is never saved as a "no".
final class MembershipAnswerTests: XCTestCase {
    // MARK: The alias lookup

    func testAFailedLookupKeepsTheKnownSpace() {
        let after = ChatSession.oneRoom(after: .failed, known: "!one:x", missing: false)
        XCTAssertEqual(after.id, "!one:x")
        XCTAssertFalse(after.missing)
    }

    func testAFailedFirstLookupStaysUnknown() {
        let after = ChatSession.oneRoom(after: .failed, known: nil, missing: false)
        XCTAssertNil(after.id)
        XCTAssertEqual(ChatSession.access(oneRoomID: after.id, aliasMissing: after.missing, stored: nil, joinedOnServer: nil), .unknown)
    }

    func testAMissingAliasIsAKnownNo() {
        let after = ChatSession.oneRoom(after: .missing, known: "!one:x", missing: false)
        XCTAssertNil(after.id)
        XCTAssertTrue(after.missing)
        XCTAssertEqual(ChatSession.access(oneRoomID: after.id, aliasMissing: after.missing, stored: nil, joinedOnServer: nil), .no)
    }

    func testAFoundSpaceEndsAnEarlierMissing() {
        let after = ChatSession.oneRoom(after: .room("!one:x"), known: nil, missing: true)
        XCTAssertEqual(after.id, "!one:x")
        XCTAssertFalse(after.missing)
    }

    // MARK: The membership

    func testNoAnswerFromJoinedRoomsIsUnknown() {
        XCTAssertEqual(ChatSession.access(oneRoomID: "!one:x", aliasMissing: false, stored: nil, joinedOnServer: nil), .unknown)
    }

    func testJoinedRoomsAnswers() {
        XCTAssertEqual(ChatSession.access(oneRoomID: "!one:x", aliasMissing: false, stored: nil, joinedOnServer: true), .joined)
        XCTAssertEqual(ChatSession.access(oneRoomID: "!one:x", aliasMissing: false, stored: nil, joinedOnServer: false), .no)
    }

    func testTheStoredSpaceAnswers() {
        XCTAssertEqual(ChatSession.access(oneRoomID: "!one:x", aliasMissing: false, stored: .joined, joinedOnServer: nil), .joined)
        XCTAssertEqual(ChatSession.access(oneRoomID: "!one:x", aliasMissing: false, stored: .invited, joinedOnServer: nil), .invited)
        XCTAssertEqual(ChatSession.access(oneRoomID: "!one:x", aliasMissing: false, stored: .left, joinedOnServer: nil), .no)
        XCTAssertEqual(ChatSession.access(oneRoomID: "!one:x", aliasMissing: false, stored: .banned, joinedOnServer: nil), .no)
    }

    // MARK: The warm start

    func testAnUnknownIsNotSaved() {
        XCTAssertFalse(ChatSession.savesWarmStart(membershipKnown: false))
        XCTAssertTrue(ChatSession.savesWarmStart(membershipKnown: true))
    }

    /// Saved, then read at the next launch: a member stays one, an answered "no" stays one, and
    /// an older file's "no" (written while nothing was known) is unknown.
    func testTheSavedMembershipAfterARelaunch() throws {
        func relaunch(_ warm: WarmStart) throws -> Bool? {
            try JSONDecoder().decode(WarmStart.self, from: JSONEncoder().encode(warm)).membership
        }
        let member = WarmStart(blogRoomID: nil, oneRoomID: "!one:x", oneChannelID: nil, isMember: true,
                               channels: ["!c:x"], spaceOrder: [], oneRooms: [], membershipKnown: true)
        XCTAssertEqual(try relaunch(member), true)
        var no = member
        no.isMember = false
        XCTAssertEqual(try relaunch(no), false)
        var older = no
        older.membershipKnown = nil
        XCTAssertNil(try relaunch(older))
        // A file written before the field existed.
        let old = #"{"isMember":false,"channels":[],"spaceOrder":[],"oneRooms":[]}"#
        XCTAssertNil(try JSONDecoder().decode(WarmStart.self, from: Data(old.utf8)).membership)
    }
}

/// A late answer is saved, and the network coming back ends the requests' backoff (ios#572).
final class LateMembershipAnswerTests: XCTestCase {
    func testTheFirstAnswerAfterTheStartIsSaved() {
        XCTAssertTrue(ChatSession.savesAfterAnswer(wasKnown: false, nowKnown: true, firstLookDone: true))
        // The start's own look: the start loads and saves itself, no second round trip.
        XCTAssertFalse(ChatSession.savesAfterAnswer(wasKnown: false, nowKnown: true, firstLookDone: false))
        // Known before, or still unknown: nothing new to save here.
        XCTAssertFalse(ChatSession.savesAfterAnswer(wasKnown: true, nowKnown: true, firstLookDone: true))
        XCTAssertFalse(ChatSession.savesAfterAnswer(wasKnown: false, nowKnown: false, firstLookDone: true))
    }

    func testTheNetworkComingBackEndsThePause() {
        var pause = RequestPause()
        let now = Date()
        for n in 0..<7 { pause.failed("GET /\(n)", at: now, jitter: 1) }
        XCTAssertTrue(pause.isPaused(at: now.addingTimeInterval(30)), "the backoff should hold back a request")
        pause.networkBack()
        XCTAssertFalse(pause.isPaused(at: now), "the network is back, but the request still does not go out")
        XCTAssertEqual(pause.failures, 0)
    }

    func testTheBackoffDoublesToAMinute() {
        var pause = RequestPause()
        let now = Date()
        pause.failed("GET /a", at: now, jitter: 1)
        XCTAssertTrue(pause.isPaused(at: now.addingTimeInterval(0.9)))
        XCTAssertFalse(pause.isPaused(at: now.addingTimeInterval(1.1)))
        for n in 0..<10 { pause.failed("GET /\(n)", at: now, jitter: 1) }
        XCTAssertFalse(pause.isPaused(at: now.addingTimeInterval(60.1)))
        // An answer resets the count, not a pause already running.
        pause.answered("GET /a")
        XCTAssertEqual(pause.failures, 0)
    }
}
