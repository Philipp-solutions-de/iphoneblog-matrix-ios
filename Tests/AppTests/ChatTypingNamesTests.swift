import Combine
@testable import IBChatKit
import XCTest

/// hub#138: the "schreibt …" line never shows the server part of a user ID.
final class ChatTypingNamesTests: XCTestCase {
    private let anna = "@anna:example.org", ben = "@ben:example.org:8448"

    func testDisplayName() {
        XCTAssertEqual(ChatTypingNames.names(of: [anna]) { _ in "Anna" }, ["Anna"])
    }

    func testWithoutDisplayNameThePartBeforeTheColon() {
        XCTAssertEqual(ChatTypingNames.names(of: [anna, ben]) { _ in nil }, ["@anna", "@ben"])
        XCTAssertEqual(ChatTypingNames.names(of: [anna]) { _ in " " }, ["@anna"])
        XCTAssertEqual(ChatTypingNames.names(of: [anna]) { $0 }, ["@anna"], "a full ID as the display name")
    }

    /// Anna types before the member list is there: her short ID first, then her name, without a
    /// new typing update. A list that changes nothing, or changes while nobody types, sends nothing.
    func testNameFollowsOnceTheMembersAreLoaded() {
        let typing = CurrentValueSubject<[String], Never>([])
        let members = CurrentValueSubject<[String: String], Never>([:])
        var shown: [[String]] = []
        let lookups = members.map { list -> ChatTypingNames.Lookup in { list[$0] } }
        let line = ChatTypingNames.publisher(typing: typing, displayNames: lookups).sink { shown.append($0) }
        defer { line.cancel() }

        typing.send([anna])
        XCTAssertEqual(shown, [[], ["@anna"]])
        members.send([anna: "Anna"])
        XCTAssertEqual(shown, [[], ["@anna"], ["Anna"]])
        members.send([anna: "Anna", ben: "Ben"])
        XCTAssertEqual(shown.count, 3, "the same names went out again")
        typing.send([])
        members.send([anna: "Anna B."])
        XCTAssertEqual(shown, [[], ["@anna"], ["Anna"], []])
    }
}
