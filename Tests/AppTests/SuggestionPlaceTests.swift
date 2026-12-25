@testable import IBChatKit
import XCTest

/// A suggestion picked when the list is older than the text (hub#208): it must not replace a place
/// that is gone. Each case then does what the message field does with it.
@MainActor
final class SuggestionPlaceTests: XCTestCase {
    private let person = SuggestionItem.SuggestionType.user(.init(id: "@anna:example.org", displayName: "Anna", avatarURL: nil))
    private let everyone = SuggestionItem.SuggestionType.allUsers(.room(id: "!room:example.org", name: "Room", avatarURL: nil))
    private let room = SuggestionItem.SuggestionType.room(.init(id: "!room:example.org", canonicalAlias: "#room:example.org", name: "Room",
                                                                avatar: .room(id: "!room:example.org", name: "Room", avatarURL: nil)))

    /// The field's text after the pick, or nil when the pick was refused.
    private func pick(_ type: SuggestionItem.SuggestionType, typed: String, at location: Int, in text: String) throws -> String? {
        let range = NSRange(location: location, length: (typed as NSString).length)
        let item = SuggestionItem(suggestionType: type, range: range, rawSuggestionText: String(typed.dropFirst()))
        guard item.stillStands(in: text) else { return nil }
        let field = NSMutableAttributedString(string: text)
        let url = try XCTUnwrap(URL(string: "https://example.org"))
        switch type {
        case .user(let user):
            MentionBuilder().handleUserMention(for: field, in: range, url: url, userID: user.id, userDisplayName: user.displayName)
        case .allUsers:
            MentionBuilder().handleAllUsersMention(for: field, in: range)
        case .room(let room):
            MentionBuilder().handleRoomAliasMention(for: field, in: range, url: url, roomAlias: room.canonicalAlias, roomDisplayName: room.name)
        case .emoji:
            XCTFail("an emoji has its own way")
        }
        return field.string
    }

    func testAPickBehindTheTextsEndIsRefused() throws {
        XCTAssertNil(try pick(person, typed: "@an", at: 6, in: "Hallo"), "person")
        XCTAssertNil(try pick(everyone, typed: "@ro", at: 6, in: "Hallo"), "everyone")
        XCTAssertNil(try pick(room, typed: "#ro", at: 6, in: "Hallo"), "room")
    }

    func testAPickPartlyBehindTheEndIsRefused() throws {
        XCTAssertNil(try pick(person, typed: "@anna", at: 6, in: "Hallo @a"))
    }

    func testAPickAfterTheFieldWasEmptiedIsRefused() throws {
        XCTAssertNil(try pick(person, typed: "@", at: 0, in: ""))
    }

    /// Long enough, but other words stand there now: they must stay.
    func testAPickOverOtherWordsIsRefused() throws {
        XCTAssertNil(try pick(person, typed: "@an", at: 0, in: "Hallo zusammen"))
    }

    func testAPickOnTheTypedNameGoesIn() throws {
        XCTAssertEqual(try pick(person, typed: "@an", at: 6, in: "Hallo @an"), "Hallo \u{FFFC}")
        XCTAssertEqual(try pick(everyone, typed: "@", at: 0, in: "@ hallo"), "\u{FFFC} hallo")
        XCTAssertEqual(try pick(room, typed: "#ro", at: 0, in: "#ro"), "\u{FFFC}")
    }

    /// Places count in UTF-16, as the text field does.
    func testAnEmojiBeforeTheNameDoesNotShiftThePlace() throws {
        XCTAssertEqual(try pick(person, typed: "@an", at: 3, in: "👍 @an"), "👍 \u{FFFC}")
    }
}
