import IBChatKit
@testable import iphoneblog
import XCTest

/// #236: in an article discussion the ＠ list offers only people who wrote in it and the team.
final class MentionScopeTests: XCTestCase {
    private let team: Set<String> = ["@kyrios:iphoneblog.de"]

    func testDiscussionOffersParticipantsAndTeamOnly() {
        let participants: Set<String> = ["@alex:iphoneblog.de"]
        XCTAssertTrue(ChatMentionScope.mayMention("@alex:iphoneblog.de", participants: participants, team: team))
        XCTAssertTrue(ChatMentionScope.mayMention("@kyrios:iphoneblog.de", participants: participants, team: team))
        XCTAssertFalse(ChatMentionScope.mayMention("@bystander:iphoneblog.de", participants: participants, team: team))
    }

    func testEmptyDiscussionOffersTheTeam() {
        XCTAssertTrue(ChatMentionScope.mayMention("@kyrios:iphoneblog.de", participants: [], team: team))
        XCTAssertFalse(ChatMentionScope.mayMention("@alex:iphoneblog.de", participants: [], team: team))
    }

    /// #one rooms and their threads: everyone, as before.
    func testOutsideADiscussionEveryoneIsOffered() {
        XCTAssertTrue(ChatMentionScope.mayMention("@bystander:iphoneblog.de", participants: nil, team: []))
        XCTAssertTrue(ChatMentionScope.mayMentionEveryone(participants: nil))
    }

    func testNoAtRoomInADiscussion() {
        XCTAssertFalse(ChatMentionScope.mayMentionEveryone(participants: []))
        XCTAssertFalse(ChatMentionScope.mayMentionEveryone(participants: ["@alex:iphoneblog.de"]))
    }

    /// The web's rule (chat-web#79): power level 50 and up in the Blog room, bots left out.
    func testTeamIsModeratorsAndAdminsWithoutBots() {
        let levels = ["@kyrios:iphoneblog.de": 100, "@mod:iphoneblog.de": 50, "@alex:iphoneblog.de": 0,
                      "@helper:iphoneblog.de": 49, "@blogbot:iphoneblog.de": 100]
        XCTAssertEqual(ChatMentionScope.team(powerLevels: levels, bots: ["@blogbot:iphoneblog.de"]),
                       ["@kyrios:iphoneblog.de", "@mod:iphoneblog.de"])
    }

    func testNoBotInADiscussion() {
        XCTAssertFalse(ChatMentionScope.mayMention("@blogbot:iphoneblog.de", participants: ["@blogbot:iphoneblog.de"],
                                                   team: [], bots: ["@blogbot:iphoneblog.de"]))
    }

    func testDiscussionOrderRepliersFirstAtMostSix() {
        let ids = ["@t1", "@p1", "@t2", "@p2", "@t3", "@t4", "@t5"]
        XCTAssertEqual(ChatMentionScope.ordered(ids, participants: ["@p1", "@p2"]),
                       ["@p1", "@p2", "@t1", "@t2", "@t3", "@t4"])
        XCTAssertEqual(ChatMentionScope.ordered(ids, participants: nil), ids)
    }

    func testThreadSendersAndNextPage() {
        let page = Data("""
        {"chunk":[{"sender":"@alex:iphoneblog.de","type":"m.room.message","content":{"body":"a"}},
                  {"sender":"@kyrios:iphoneblog.de","type":"m.room.message","content":{"body":"b"}},
                  {"sender":"@poll:iphoneblog.de","type":"m.poll.start","content":{"body":"c"}}],
         "next_batch":"t2"}
        """.utf8)
        let result = ChatSession.threadSenders(page)
        XCTAssertEqual(result.senders, ["@alex:iphoneblog.de", "@kyrios:iphoneblog.de"])
        XCTAssertEqual(result.next, "t2")
        XCTAssertNil(ChatSession.threadSenders(Data(#"{"chunk":[]}"#.utf8)).next)
        XCTAssertEqual(ChatSession.threadSenders(Data("nope".utf8)).senders, [])
    }

    /// A deleted reply does not make its sender a participant, as on the web.
    func testDeletedReplyDoesNotCount() {
        let page = Data("""
        {"chunk":[{"sender":"@gone:iphoneblog.de","type":"m.room.message","content":{},"unsigned":{"redacted_because":{}}},
                  {"sender":"@alex:iphoneblog.de","type":"m.room.message","content":{"body":"Hi"}}]}
        """.utf8)
        XCTAssertEqual(ChatSession.threadSenders(page).senders, ["@alex:iphoneblog.de"])
    }
}
