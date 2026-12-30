import SwiftUI
import XCTest
@testable import iphoneblog

/// The search's filter "Mitglieder" (hub#206) and the switch that takes a member out of it.
@MainActor
final class MemberSearchTests: XCTestCase {
    private func marks(_ text: AttributedString) -> [String] {
        text.runs.filter { $0.attributes[AttributeScopes.SwiftUIAttributes.ForegroundColorAttribute.self] == Theme.teal }
            .map { String(text[$0.range].characters) }
    }

    private static let answer = Data("""
    {"limited":true,"de.iphoneblog.member_search":true,"results":[
      {"user_id":"@marco.lenz:example.org","display_name":"Marco Lenz","avatar_url":"mxc://example.org/a"},
      {"user_id":"@tobias:example.org","display_name":"Tobias Marquardt"},
      {"user_id":"@mara:example.org","display_name":"Kim Beispiel"},
      {"user_id":"@marlene:example.org","display_name":null},
      {"user_id":"@marco.lenz:example.org","display_name":"Marco Lenz"},
      {"user_id":"@marbot:example.org","display_name":"Marbot"}
    ]}
    """.utf8)

    // MARK: The answer

    func testTheAnswerShowsNameAndHandleWithTheMatchMarked() throws {
        let page = try MemberSearch.page(Self.answer, term: "mar") { $0 == "@marbot:example.org" }
        XCTAssertTrue(page.hasMore)
        XCTAssertEqual(page.hits.map(\.name), ["Marco Lenz", "Tobias Marquardt", "Kim Beispiel", "@marlene"], "left out, twice, or the server's part shows")
        XCTAssertEqual(page.hits.map { String($0.shownHandle.characters) }, ["@marco.lenz", "@tobias", "@mara", "@marlene"])
        XCTAssertEqual(page.hits.map { marks($0.shownName) }, [["Mar"], ["Mar"], [], ["mar"]])
        XCTAssertEqual(page.hits.map { marks($0.shownHandle) }, [[], [], ["mar"], []], "the handle is marked only when the name has no match")
    }

    /// Without the server's rules its answer may name someone who does not want to be found.
    func testAnAnswerWithoutTheServersWordNamesNobody() {
        for word in ["", #""de.iphoneblog.member_search":false,"#, #""de.iphoneblog.member_search":null,"#, #""de.iphoneblog.member_search":"true","#] {
            let answer = Data("{\(word)\"results\":[{\"user_id\":\"@marco:example.org\"}]}".utf8)
            XCTAssertThrowsError(try MemberSearch.page(answer, term: "mar") { _ in false }, word)
        }
    }

    func testMarksStandAtTheStartOfWordsWhateverCaseAndAccents() {
        XCTAssertEqual(marks(MemberSearch.marked("Ömer Lamar-Marx", "mar").text), ["Mar"])
        XCTAssertEqual(marks(MemberSearch.marked("Ömer Beispiel", "ome bei").text), ["Öme", "Bei"])
        XCTAssertFalse(MemberSearch.marked("Tamara", "mar").found)
    }

    func testNothingIsAskedBelowThreeLetters() {
        XCTAssertNil(MemberSearch.term(""))
        XCTAssertNil(MemberSearch.term(" ma "))
        XCTAssertNil(MemberSearch.term("@ma"))
        XCTAssertNil(MemberSearch.term("m . a"))
        XCTAssertEqual(MemberSearch.term(" @mar "), "mar")
        XCTAssertEqual(MemberSearch.term("Marco L"), "Marco L")
    }

    // MARK: Whether the server has it

    func testOnlyAClearYesIsAYes() {
        func word(_ json: String, _ status: Int = 200) -> MemberSearchOffer.Word { MemberSearch.word(Data(json.utf8), status) }
        XCTAssertEqual(word(#"{"limited":false,"results":[],"de.iphoneblog.member_search":true}"#), .yes)
        for value in ["false", "null", "1", #""true""#, "{}"] {
            XCTAssertEqual(word("{\"limited\":false,\"results\":[],\"de.iphoneblog.member_search\":\(value)}"), .no, value)
        }
        for unknown in [#"{"limited":false,"results":[]}"#, #"{"de.iphoneblog.member_search":true}"#, "{}", "[]", "", "<html>"] {
            XCTAssertEqual(word(unknown), .no, unknown)
        }
        for status in [400, 403, 404] { XCTAssertEqual(word(#"{"results":[],"de.iphoneblog.member_search":true}"#, status), .no, "\(status)") }
        for status in [401, 429, 500, 503] { XCTAssertEqual(word("{}", status), .noAnswer, "\(status)") }
    }

    /// The offer with a clock and answers of its own.
    @MainActor private final class Server {
        var word = MemberSearchOffer.Word.noAnswer, isMember: Bool? = true
        var asked = 0, shown: [Bool] = [], now = Date(timeIntervalSince1970: 1_800_000_000)
        let offer = MemberSearchOffer()

        init() {
            offer.attach(.init(ask: { [unowned self] in asked += 1; return word }, isMember: { [unowned self] in isMember },
                               show: { [unowned self] in shown.append($0) }, now: { [unowned self] in now }))
        }
    }

    func testNothingShowsUntilTheServerSaysYes() async {
        let server = Server()
        XCTAssertFalse(server.offer.isOn)
        for word in [MemberSearchOffer.Word.noAnswer, .no] {
            server.word = word
            _ = await server.offer.turn()
            XCTAssertFalse(server.offer.isOn, "\(word)")
            server.now += MemberSearchOffer.answerLasts
        }
        XCTAssertEqual(server.shown, [])
        server.word = .yes
        _ = await server.offer.turn()
        XCTAssertTrue(server.offer.isOn)
        XCTAssertEqual(server.shown, [true])
        XCTAssertEqual(server.asked, 3)
    }

    func testAfterNoAnswerItAsksAgainSoonAndAfterAnAnswerAnHourLater() async {
        let server = Server()
        let pause = await server.offer.turn()
        XCTAssertLessThanOrEqual(pause, .seconds(5))
        _ = await server.offer.turn()
        XCTAssertEqual(server.asked, 1, "asked again without a pause")
        server.now += 5
        server.word = .yes
        _ = await server.offer.turn()
        server.now += MemberSearchOffer.answerLasts - 1
        _ = await server.offer.turn()
        XCTAssertEqual(server.asked, 2)
        server.now += 1
        server.word = .no
        _ = await server.offer.turn()
        XCTAssertEqual(server.shown, [true, false], "turned off on the server, and still there")
    }

    func testAnAnswerWithoutTheWordAndTheEndOfTheSessionTakeItAway() async {
        for end in [{ (offer: MemberSearchOffer) in offer.sayNo() }, { $0.stop() }] {
            let server = Server()
            server.word = .yes
            _ = await server.offer.turn()
            end(server.offer)
            XCTAssertFalse(server.offer.isOn)
            XCTAssertEqual(server.shown, [true, false])
        }
    }

    func testOutsideOneNobodyIsAsked() async {
        let server = Server()
        server.word = .yes
        for isMember in [nil, false] as [Bool?] {
            server.isMember = isMember
            _ = await server.offer.turn()
        }
        XCTAssertEqual(server.asked, 0)
        server.isMember = true
        _ = await server.offer.turn()
        server.isMember = false
        _ = await server.offer.turn()
        XCTAssertEqual(server.shown, [true, false], "still there after leaving #one")
    }

    // MARK: The model

    private final class Asked { var terms: [String] = [] }

    private func hit(_ id: String) -> MemberHit { MemberHit(id: id, name: id, shownName: AttributedString(id), shownHandle: "") }

    private func settle(_ model: SiteSearchModel) async throws {
        for _ in 0..<200 where model.state == .searching { try await Task.sleep(for: .milliseconds(10)) }
    }

    func testTheFilterAsksForPeopleOnceAndNeverTheSiteSearch() async throws {
        let model = SiteSearchModel(), asked = Asked()
        var site = 0
        model.setTransport { _ in await MainActor.run { site += 1 }; throw URLError(.badServerResponse) }
        model.setMemberSearch { term in
            asked.terms.append(term)
            return MemberSearchPage(hits: [self.hit("a"), self.hit("b")])
        }
        model.filter = .members
        XCTAssertEqual(model.state, .idle)
        for text in ["m", "ma", "mar", "marc"] { model.query = text }
        try await settle(model)
        XCTAssertEqual(asked.terms, ["marc"], "a request per letter")
        XCTAssertEqual(model.members.hits.map(\.id), ["a", "b"])
        XCTAssertEqual(site, 0)
        model.leaveOut(["a"])
        XCTAssertEqual(model.members.hits.map(\.id), ["b"], "a blocked person stays")

        model.query = "ma"
        XCTAssertEqual(model.state, .idle)
        XCTAssertTrue(model.members.hits.isEmpty, "people below three letters")
    }

    func testAnotherFilterAndLeavingOneTakeThePeopleAway() async throws {
        let model = SiteSearchModel()
        model.setTransport { _ in throw URLError(.badServerResponse) }
        model.setMemberSearch { _ in MemberSearchPage(hits: [self.hit("a")]) }
        model.query = "mar"
        model.filter = .members
        try await settle(model)
        XCTAssertEqual(model.members.hits.count, 1)
        model.filter = .posts
        XCTAssertTrue(model.members.hits.isEmpty)

        model.filter = .members
        try await settle(model)
        model.setMemberSearch(nil)
        XCTAssertEqual(model.filter, .all, "the filter stays after leaving #one")
        XCTAssertTrue(model.members.hits.isEmpty)
        XCTAssertFalse(model.findsMembers)
    }

    func testAFailureSaysSo() async throws {
        let model = SiteSearchModel()
        model.setMemberSearch { _ in throw SiteSearchError.rate }
        model.filter = .members
        model.query = "mar"
        try await settle(model)
        XCTAssertEqual(model.state, .failed(.rate))
    }

    // MARK: The switch

    func testWithoutAnEntryAMemberIsListed() async {
        let setting = MemberSearchSetting(load: { [:] }, save: { _ in XCTFail("reading wrote") })
        XCTAssertNil(setting.listed)
        await setting.refresh()
        XCTAssertEqual(setting.listed, true)
    }

    /// The server hides whoever's entry it cannot read; the switch must not say otherwise.
    func testTheSwitchReadsTheEntryAsTheServerDoes() throws {
        func listed(_ json: String) throws -> Bool {
            MemberSearchSetting.isListed(try XCTUnwrap(JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any]))
        }
        XCTAssertTrue(try listed("{}"))
        XCTAssertTrue(try listed(#"{"listed":true}"#))
        for hidden in ["false", "null", "1", #""true""#] { XCTAssertFalse(try listed("{\"listed\":\(hidden)}"), hidden) }
    }

    func testTheSwitchWritesListedAndKeepsTheRest() async throws {
        var content: [String: Any] = ["other": 1]
        let setting = MemberSearchSetting(load: { content }, save: { content = $0 })
        await setting.refresh()
        await setting.set(false)
        XCTAssertEqual(setting.listed, false)
        XCTAssertEqual(content["listed"] as? Bool, false)
        XCTAssertEqual(content["other"] as? Int, 1)
        await setting.refresh()
        XCTAssertEqual(setting.listed, false)
    }

    func testAFailedSavePutsTheSwitchBack() async {
        let setting = MemberSearchSetting(load: { [:] }, save: { _ in throw URLError(.badServerResponse) })
        await setting.refresh()
        await setting.set(false)
        XCTAssertEqual(setting.listed, true)
        XCTAssertEqual(setting.error, ReceiveContactsModel.saveFailed)
        XCTAssertFalse(setting.saving)
    }

    func testAFailedLoadLeavesTheSwitchUnknown() async {
        let setting = MemberSearchSetting(load: { throw URLError(.timedOut) }, save: { _ in })
        await setting.refresh()
        XCTAssertNil(setting.listed, "a switch that shows on although nobody knows")
        XCTAssertEqual(setting.error, ReceiveContactsModel.loadFailed)
    }
}
