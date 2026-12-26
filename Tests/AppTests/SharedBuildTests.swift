@testable import iphoneblog
import XCTest

/// The sign-in's client is built once while a build runs (ios#578): the server probe after a
/// sign-out and a sign-in tapped meanwhile get the same client, not one each.
@MainActor
final class SharedBuildTests: XCTestCase {
    func testACallerDuringABuildGetsThatBuildsValue() async throws {
        let shared = SharedBuild<Int>()
        var builds = 0
        let make: @MainActor () async throws -> Int = {
            builds += 1
            let number = builds
            try await Task.sleep(for: .milliseconds(200))
            return number
        }
        async let first = shared.value(make)
        async let second = shared.value(make)
        let (a, b) = try await (first, second)
        XCTAssertEqual(builds, 1, "a second build started while the first ran")
        XCTAssertEqual(a, b, "the two callers got different values")
    }

    func testAfterABuildTheNextCallBuildsAgain() async throws {
        let shared = SharedBuild<Int>()
        var builds = 0
        let make: @MainActor () async throws -> Int = { builds += 1; return builds }
        let a = try await shared.value(make)
        let b = try await shared.value(make)
        XCTAssertEqual([a, b], [1, 2], "a finished build was handed out again")
    }

    func testAFailedBuildLetsTheNextCallTryAgain() async throws {
        struct Failed: Error {}
        let shared = SharedBuild<Int>()
        var tries = 0
        let make: @MainActor () async throws -> Int = {
            tries += 1
            if tries == 1 { throw Failed() }
            return tries
        }
        do {
            _ = try await shared.value(make)
            XCTFail("the first build did not fail")
        } catch {}
        let value = try await shared.value(make)
        XCTAssertEqual(value, 2, "a failed build blocked the next one")
    }
}
