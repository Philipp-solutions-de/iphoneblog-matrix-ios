import XCTest
@testable import iphoneblog

/// Who is blocked, before anything is counted (ios#625).
@MainActor
final class BlockedPeopleTests: XCTestCase {
    private var answers: [Set<String>?] = []
    private var questions = 0
    private var during: () -> Void = {}

    private func people(device: Set<String>? = ["@old:x"]) -> BlockedPeople {
        BlockedPeople(server: { [unowned self] in
            questions += 1
            try? await Task.sleep(for: .milliseconds(20))
            during()
            return answers.removeFirst()
        }, device: { device })
    }

    /// The device's list is from before a block on another device: it is not asked.
    func testTheServersWordComesFirstAndIsAskedOnce() async {
        answers = [["@new:x"]]
        let people = people()
        async let list = people.ask(), counts = people.ask()
        let both = await [list, counts].compactMap { $0 }
        XCTAssertFalse(both.isEmpty)
        XCTAssertTrue(both.allSatisfy { $0 == ["@new:x"] }, "\(both)")
        let later = await people.ask()
        XCTAssertNil(later, "known")
        XCTAssertEqual(questions, 1)
    }

    func testWithoutAnAnswerTheDevicesListHoldsAndTheNextOneAsksAgain() async {
        answers = [nil, ["@new:x"]]
        let people = people()
        let first = await people.ask(), second = await people.ask()
        XCTAssertEqual(first, ["@old:x"])
        XCTAssertEqual(second, ["@new:x"])
    }

    /// The answer on its way does not know of a block made here meanwhile.
    func testABlockHereMeanwhileAsksAgain() async {
        answers = [[], ["@here:x"]]
        let people = people()
        during = { [unowned self] in if questions == 1 { people.changedHere() } }
        let answer = await people.ask()
        XCTAssertEqual(answer, ["@here:x"])
        XCTAssertEqual(questions, 2)
    }

    /// The sync's whole list is newer than the answer on its way.
    func testTheSyncIsNewer() async {
        answers = [["@gone:x"]]
        let people = people()
        during = { people.synced() }
        let answer = await people.ask()
        XCTAssertNil(answer)
    }
}
