import XCTest
@testable import iphoneblog

/// The short-lived clients of the share sheet and a push's buttons, without a stored session
/// (ios#403): each says "signed out" in its own words and opens nothing.
final class ExtensionClientTests: XCTestCase {
    /// A keychain item nobody wrote: no session.
    private let empty = SessionStore(service: "extension-client-tests.\(UUID().uuidString)", accessGroup: nil)

    func testShareWithoutSessionIsSignedOut() async {
        do {
            try await ShareSender(store: empty).send(roomID: "!r:x", text: "Hallo", pictures: [])
            XCTFail("sent without a session")
        } catch ShareError.signedOut {
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    func testPushActionWithoutSessionHasNone() async {
        do {
            _ = try await StandalonePort.open(roomID: "!r:x", store: empty)
            XCTFail("opened without a session")
        } catch SessionStoreError.noSession {
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    // MARK: - The time limit (Deadline)

    /// Work that ends in time gives its value, and its error stays its own.
    func testDeadlineGivesTheResultInTime() async throws {
        let value = try await Deadline.run(seconds: 5) { 42 }
        XCTAssertEqual(value, 42)
        struct Broken: Error {}
        do {
            _ = try await Deadline.run(seconds: 5) { () async throws -> Int in throw Broken() }
            XCTFail("no error")
        } catch is Broken {
        } catch {
            XCTFail("wrong error: \(error)")
        }
    }

    /// The notification extension's case: the SDK hangs and does not stop when cancelled. The
    /// deadline still returns on time, says "timed out after N s" (kept as the last push problem)
    /// and cancels the work.
    func testDeadlineReturnsOnTimeWhenTheWorkHangs() async {
        let cancelled = Flag()
        let started = Date()
        do {
            _ = try await Deadline.run(seconds: 0.5) { () async -> Int in
                await withTaskCancellationHandler {
                    // Ignores cancellation, as a stuck SDK call does.
                    Thread.sleep(forTimeInterval: 3)
                    return 1
                } onCancel: { cancelled.set() }
            }
            XCTFail("no time-out")
        } catch let passed as Deadline.Passed {
            XCTAssertEqual(String(describing: passed), "timed out after 0 s")
        } catch {
            XCTFail("wrong error: \(error)")
        }
        XCTAssertLessThan(Date().timeIntervalSince(started), 2.5, "waited for the hanging work")
        XCTAssertTrue(cancelled.isSet, "the work was not cancelled")
        XCTAssertEqual(String(describing: Deadline.Passed(seconds: 12)), "timed out after 12 s")
    }

    /// A push's button: a send that takes longer than the limit is an error ("Antwort nicht
    /// gesendet"), and the send is cancelled.
    func testDeadlineCancelsASlowSend() async {
        let cancelled = Flag()
        do {
            try await Deadline.run(seconds: 0.2) {
                do { try await Task.sleep(for: .seconds(10)) } catch { cancelled.set(); throw error }
            }
            XCTFail("no time-out")
        } catch is Deadline.Passed {
        } catch {
            XCTFail("wrong error: \(error)")
        }
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(cancelled.isSet)
    }

    // MARK: - Sign-out teardown

    /// What both sign-outs clear on the device (AppModel.forgetAccount).
    @MainActor
    func testForgetAccountClearsTheDevice() {
        let userID = "@forget-test:x"
        let model = AppModel(homeserverURL: "https://example.org", store: empty)
        WarmStart(blogRoomID: "!b:x", oneRoomID: nil, oneChannelID: nil, isMember: true,
                  channels: [], spaceOrder: [], oneRooms: []).save(for: userID)
        ShareTargets(userID: userID, rooms: [.init(id: "!r:x", name: "Raum")]).save()
        model.router.showMe = true
        model.router.blogRoomID = "!b:x"
        model.router.tab = .me

        model.forgetAccount(userID: userID)

        XCTAssertNil(WarmStart.load(for: userID))
        XCTAssertNil(ShareTargets.load(for: userID))
        XCTAssertNil(empty.load())
        XCTAssertFalse(model.router.showMe)
        XCTAssertNil(model.router.blogRoomID)
        XCTAssertEqual(model.router.tab, .blog)
        guard case .signedOut = model.state else { return XCTFail("state: \(model.state)") }
    }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var value = false
    var isSet: Bool { lock.lock(); defer { lock.unlock() }; return value }
    func set() { lock.lock(); value = true; lock.unlock() }
}
