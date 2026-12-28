@testable import IBChatKit
import XCTest
@testable import iphoneblog

/// The green dot (hub#237): when the app asks, what it says of itself, and what it shows, against a
/// server that is a table here. One turn is one minute of the app.
@MainActor
final class ActivePeopleTests: XCTestCase {
    private let me = "@ich:test", anna = "@anna:test", rico = "@rico:test"

    @MainActor
    private final class Server {
        var status: (Int, [String: Any]) = (200, ["presence": "offline", "status_msg": "de.iphoneblog.presence"])
        /// Answers in turn; none left: nobody changed.
        var looks: [(Int, [String: Any])] = []
        var setting: (Int, [String: Any]) = (404, [:])
        var isAway = false, refusesSetting = false
        private(set) var calls: [String] = []
        private var token = 0

        func count(_ part: String) -> Int { calls.filter { $0.contains(part) }.count }
        var last: String { calls.last ?? "" }

        func changed(_ people: [String: String]) -> (Int, [String: Any]) {
            (200, ["presence": ["events": people.map { ["type": "m.presence", "sender": $0.key, "content": ["presence": $0.value]] as [String: Any] }]])
        }

        func call(_ method: String, _ path: String, _ body: Data?) throws -> (Data, Int) {
            let json = body.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
            calls.append("\(method) \(path)" + (body.map { " " + String(decoding: $0, as: UTF8.self) } ?? ""))
            if isAway { throw URLError(.notConnectedToInternet) }
            var answer: (Int, [String: Any]) = (200, [:])
            if path.contains("/sync?") {
                answer = looks.isEmpty ? changed([:]) : looks.removeFirst()
                token += 1
                if answer.0 == 200 { answer.1["next_batch"] = "s/\(token)" }
            } else if path.contains("account_data") {
                if method == "GET" { answer = setting } else if refusesSetting { answer = (500, [:]) } else { setting = (200, json) }
            } else if method == "GET" { answer = status }
            return (try JSONSerialization.data(withJSONObject: answer.1), answer.0)
        }
    }

    private let server = Server()
    private let dots = ChatActive()
    private var now = Date(timeIntervalSince1970: 1_000_000)
    private var isMember: Bool? = true

    private func model() -> ActivePeople {
        let model = ActivePeople(dots: dots)
        model.attach(.init(server: ActivePeopleServer(userID: me) { [server] in try server.call($0, $1, $2) },
                           isMember: { [unowned self] in isMember }, now: { [unowned self] in now }))
        model.used()
        return model
    }

    private func minute(_ model: ActivePeople, _ minutes: Double = 1) async {
        now += minutes * 60
        _ = await model.turn()
    }

    private func until(_ what: String, _ isTrue: () -> Bool) async throws {
        for _ in 0..<300 where !isTrue() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(isTrue(), what)
    }

    // MARK: The server's yes

    func testOnlyTheServersOwnWordIsAYes() async {
        let answers: [(Int, [String: Any], ActivePeopleServer.Switch)] = [
            (200, ["presence": "offline", "status_msg": "de.iphoneblog.presence"], .on),
            (200, ["presence": "offline"], .off), (200, ["presence": "online", "status_msg": "im Urlaub"], .off),
            (403, ["errcode": "M_FORBIDDEN"], .off), (404, [:], .off),
            (401, [:], .noAnswer), (429, [:], .noAnswer), (502, [:], .noAnswer),
        ]
        for (status, json, expected) in answers {
            server.status = (status, json)
            let answer = await ActivePeopleServer(userID: me, call: server.call).isOn()
            XCTAssertEqual(answer, expected, "\(status) \(json)")
        }
    }

    /// A no: nothing on screen, and one question an hour is all the server hears.
    func testANoIsNothingAtAll() async {
        server.status = (200, ["presence": "offline"])
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        for _ in 0..<59 {
            _ = await model.turn()
            now += 60
            model.used()
        }
        XCTAssertEqual(server.calls, ["GET /_matrix/client/v3/presence/%40ich%3Atest/status"])
        XCTAssertFalse(model.isOn)
        XCTAssertNil(model.shows, "a switch for something that is not there")
        XCTAssertEqual(dots.userIDs, [])
        now += 60
        _ = await model.turn()
        XCTAssertEqual(server.calls.count, 2, "asked again after an hour")
    }

    func testAYesThatIsTakenBackTakesTheDotsAway() async {
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        _ = await model.turn()
        XCTAssertEqual(dots.userIDs, [anna])
        server.status = (200, ["presence": "offline"])
        for _ in 0..<10 { model.used(); await minute(model) }
        XCTAssertFalse(model.isOn)
        XCTAssertEqual(dots.userIDs, [])
        let looks = server.count("/sync?")
        model.used()
        await minute(model)
        XCTAssertEqual(server.count("/sync?"), looks)
    }

    func testOutsideOneNothingIsAsked() async {
        for answer in [nil, false] as [Bool?] {
            isMember = answer
            _ = await model().turn()
        }
        XCTAssertEqual(server.calls, [])
    }

    // MARK: Once a minute

    /// The first answer may be two minutes old, so the app asks again at once from where it ends.
    func testTheFirstLookAsksTwiceAndThenOnceAMinute() async throws {
        server.looks = [server.changed([anna: "online", rico: "online"]), server.changed([rico: "offline"])]
        let model = model()
        _ = await model.turn()
        XCTAssertEqual(dots.userIDs, [anna])
        let looks = server.calls.filter { $0.contains("/sync?") }
        XCTAssertEqual(looks.count, 2)
        XCTAssertTrue(looks.allSatisfy { $0.contains("sync?timeout=0&set_presence=online&filter=") }, "\(looks)")
        XCTAssertFalse(looks[0].contains("since="))
        XCTAssertTrue(looks[1].hasSuffix("&since=s%2F1"), looks[1])
        let query = try XCTUnwrap(looks[0].components(separatedBy: "filter=").last?.removingPercentEncoding)
        let filter = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(query.utf8)) as? [String: Any])
        XCTAssertEqual((filter["room"] as? [String: Any])?["rooms"] as? [String], [], "no rooms, no messages")
        XCTAssertEqual((filter["presence"] as? [String: Any])?["types"] as? [String], ["m.presence"])

        server.looks = [server.changed([rico: "online"])]
        await minute(model)
        XCTAssertEqual(server.count("/sync?"), 3)
        XCTAssertTrue(server.last.hasSuffix("&since=s%2F2"), server.last)
        XCTAssertEqual(dots.userIDs, [anna, rico])
        // Nobody changed: they stay.
        await minute(model)
        XCTAssertEqual(dots.userIDs, [anna, rico])
    }

    /// Only "online" is a dot, whatever else a server may say.
    func testNothingButActiveIsADot() async {
        server.looks = [server.changed([anna: "unavailable", rico: "busy"])]
        _ = await model().turn()
        XCTAssertEqual(dots.userIDs, [])
    }

    func testAPlaceTheServerForgotStartsOver() async {
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        _ = await model.turn()
        server.looks = [(400, ["errcode": "M_UNKNOWN"])]
        await minute(model)
        XCTAssertEqual(dots.userIDs, [], "who is still there is not known")
        server.looks = [server.changed([rico: "online"])]
        await minute(model)
        XCTAssertFalse(server.calls.filter { $0.contains("/sync?") }[3].contains("since="))
        XCTAssertEqual(dots.userIDs, [rico])
    }

    /// One lost answer changes nothing. After two and a half minutes nobody knows any more.
    func testWithoutAnAnswerTheDotsGo() async {
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        _ = await model.turn()
        server.isAway = true
        await minute(model)
        await minute(model)
        XCTAssertEqual(dots.userIDs, [anna])
        await minute(model)
        XCTAssertEqual(dots.userIDs, [])
        server.isAway = false
        await minute(model)
        XCTAssertEqual(dots.userIDs, [anna], "the next answer brings the others back")
    }

    // MARK: In use

    func testTenMinutesWithoutATouch() async throws {
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        _ = await model.turn()
        for _ in 0..<9 { await minute(model) }
        XCTAssertEqual(server.count("PUT"), 0)
        XCTAssertEqual(dots.userIDs, [anna])
        await minute(model)
        try await until("it says so once") { server.count(#"PUT /_matrix/client/v3/presence/%40ich%3Atest/status {"presence":"offline"}"#) == 1 }
        XCTAssertEqual(dots.userIDs, [], "nobody asks any more who is there")
        let calls = server.calls.count
        for _ in 0..<30 { await minute(model) }
        XCTAssertEqual(server.calls.count, calls, "an app nobody uses asks nothing")
        model.used()
        _ = await model.turn()
        XCTAssertTrue(server.last.contains("set_presence=online") && server.last.contains("since="), server.last)
        XCTAssertEqual(dots.userIDs, [anna])
    }

    func testBehindItSaysSoAndIsSilent() async throws {
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        model.setInFront(true)
        try await until("the dot") { dots.userIDs == [anna] }
        model.setInFront(false)
        XCTAssertEqual(dots.userIDs, [], "what was true when it left is not when it comes back")
        try await until("gone") { server.count("PUT") == 1 }
        let calls = server.calls.count
        model.used()
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(server.calls.count, calls)
        model.setInFront(true)
        try await until("at once") { server.count("/sync?") == 3 }
        try await until("the dot is back") { dots.userIDs == [anna] }
    }

    func testSignedOutNothingStays() async {
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        _ = await model.turn()
        model.stop()
        XCTAssertEqual(dots.userIDs, [])
        XCTAssertFalse(model.isOn)
        let calls = server.calls.count
        _ = await model.turn()
        XCTAssertEqual(server.calls.count, calls)
    }

    // MARK: The own switch

    /// Off: the app never says "active", and still sees the others.
    func testSwitchedOff() async throws {
        server.setting = (200, ["show": false])
        server.looks = [server.changed([anna: "online"])]
        let model = model()
        _ = await model.turn()
        XCTAssertEqual(model.shows, false)
        XCTAssertEqual(server.count("set_presence=online"), 0)
        XCTAssertEqual(server.count("set_presence=offline"), 2)
        XCTAssertEqual(dots.userIDs, [anna])

        let isTaken = await model.setShows(true)
        XCTAssertTrue(isTaken)
        XCTAssertEqual(server.setting.1["show"] as? Bool, true)
        await minute(model)
        XCTAssertTrue(server.last.contains("set_presence=online"), server.last)
    }

    /// As the server reads it: no word is on, anything but a plain yes is off.
    func testHowTheSettingIsRead() async {
        let settings: [(Int, [String: Any], Bool?)] = [
            (404, [:], true), (200, [:], true), (200, ["show": true], true), (200, ["show": false], false), (200, ["show": "ja"], false), (500, [:], nil),
        ]
        for (status, json, expected) in settings {
            server.setting = (status, json)
            let shows = await ActivePeopleServer(userID: me, call: server.call).shows()
            XCTAssertEqual(shows, expected, "\(status) \(json)")
        }
    }

    func testAChoiceTheServerDoesNotTake() async {
        let model = model()
        _ = await model.turn()
        server.refusesSetting = true
        let isTaken = await model.setShows(false)
        XCTAssertFalse(isTaken)
        XCTAssertEqual(model.shows, true)
    }

    // MARK: Drawing

    /// Only the one who came or went is told. A row that shows somebody else hears nothing.
    func testOnlyWhoChangedIsDrawnAgain() {
        dots.show([rico])
        nonisolated(unsafe) var told: [String] = []
        for id in [anna, rico, me] {
            withObservationTracking { _ = dots.person(id).isActive } onChange: { told.append(id) }
        }
        dots.show([rico, anna])
        XCTAssertEqual(told, [anna])
        XCTAssertTrue(dots.person(rico).isActive)
        dots.show([anna])
        XCTAssertEqual(told, [anna, rico])
    }
}
