@testable import IBChatKit
import SwiftUI
import XCTest

/// Up to three faces on a thread's card (ios#608): newest replier first, each once, without the
/// people this account blocked and without a gap, and a card that is as tall before the
/// pictures come as after, so the list does not move (ios#555, ios#566).
@MainActor
final class ChatThreadFacesTests: XCTestCase {
    private func person(_ id: String, picture: Bool = false) -> TimelineItemSender {
        TimelineItemSender(id: "@\(id):test", displayName: id.capitalized,
                           avatarURL: picture ? URL(string: "mxc://test/\(id)") : nil)
    }

    private func ids(_ faces: [TimelineItemSender]) -> [String] { faces.map(\.id) }

    func testOneReplierShowsOneFace() {
        XCTAssertEqual(ids(ChatThreadFaces.shown([person("alex")], blocked: [])), ["@alex:test"])
    }

    func testThreeRepliersShowThreeNewestFirst() {
        let faces = ChatThreadFaces.shown([person("chris"), person("bea"), person("alex")], blocked: [])
        XCTAssertEqual(ids(faces), ["@chris:test", "@bea:test", "@alex:test"])
    }

    func testFiveRepliersShowTheThreeNewestEachOnce() {
        let faces = ChatThreadFaces.shown([person("eve"), person("eve"), person("dan"), person("chris"),
                                           person("bea"), person("alex")], blocked: [])
        XCTAssertEqual(ids(faces), ["@eve:test", "@dan:test", "@chris:test"])
    }

    func testABlockedPersonLeavesNoGap() {
        let faces = ChatThreadFaces.shown([person("dan"), person("chris"), person("bea"), person("alex")],
                                          blocked: ["@chris:test"])
        XCTAssertEqual(ids(faces), ["@dan:test", "@bea:test", "@alex:test"])
        XCTAssertEqual(ChatThreadFaces.shown([person("chris")], blocked: ["@chris:test"]).count, 0)
    }

    /// As the web chat: the start post is the thread's oldest message, so its writer comes last.
    func testWhoStartedTheThreadComesLast() {
        XCTAssertEqual(ids(ChatThreadFaces.shown([person("bea")], starter: person("alex"), blocked: [])), ["@bea:test", "@alex:test"])
        XCTAssertEqual(ids(ChatThreadFaces.shown([person("alex"), person("bea")], starter: person("alex"), blocked: [])),
                       ["@alex:test", "@bea:test"], "who also replied has one face")
        XCTAssertEqual(ids(ChatThreadFaces.shown([person("dan"), person("chris"), person("bea")], starter: person("alex"), blocked: [])),
                       ["@dan:test", "@chris:test", "@bea:test"], "three repliers leave no room")
        XCTAssertEqual(ids(ChatThreadFaces.shown([person("dan"), person("chris"), person("bea")], starter: person("alex"), blocked: ["@chris:test"])),
                       ["@dan:test", "@bea:test", "@alex:test"], "a blocked replier makes room")
        XCTAssertEqual(ids(ChatThreadFaces.shown([person("bea")], starter: person("alex"), blocked: ["@alex:test"])), ["@bea:test"])
    }

    func testABlockRedrawsAtOnce() {
        let blocked = ChatKitBlocked.shared
        blocked.set([])
        defer { blocked.forget() }
        var changes = 0
        let watch = blocked.objectWillChange.sink { changes += 1 }
        blocked.set(["@chris:test"])
        blocked.set(["@chris:test"])
        XCTAssertEqual(changes, 1, "a new list redraws, the same one does not")
        XCTAssertEqual(blocked.ids, ["@chris:test"])
        watch.cancel()
    }

    func testVoiceOverSaysTheNamesOnce() {
        XCTAssertNil(ChatThreadFaces.spoken([]))
        XCTAssertEqual(ChatThreadFaces.spoken([person("alex")]), "mit Alex")
        XCTAssertEqual(ChatThreadFaces.spoken([person("chris"), person("bea"), person("alex")]), "mit Chris, Bea und Alex")
        let deleted = TimelineItemSender(id: "@gone:test", displayName: ChatKitDeletedAccounts.anonName)
        XCTAssertEqual(ChatThreadFaces.spoken([deleted]), "mit \(ChatKitDeletedAccounts.anonName)")
    }

    // MARK: The card's height

    /// No picture ever comes, as while they load. With no provider at all a face with a picture stops a debug build
    /// (`LoadableImage`); the app always has one.
    private nonisolated struct StillLoading: MediaProviderProtocol {
        func imageFromSource(_ source: MediaSourceProxy?, size: CGSize?) -> UIImage? { nil }
        func loadImageDataFromSource(_ source: MediaSourceProxy) async -> Result<Data, MediaProviderError> { .failure(.failedRetrievingImage) }
        func loadImageRetryingOnReconnection(_ source: MediaSourceProxy, size: CGSize?) -> Task<UIImage, Error> {
            Task { throw MediaProviderError.failedRetrievingImage }
        }

        func loadThumbnailForSource(source: MediaSourceProxy, size: CGSize) async -> Result<Data, MediaProviderError> { .failure(.failedRetrievingThumbnail) }
        func loadFileFromSource(_ source: MediaSourceProxy, filename: String?) async -> Result<MediaFileHandleProxy, MediaProviderError> { .failure(.failedRetrievingFile) }
    }

    private func cardHeight(_ faces: [TimelineItemSender], name: String? = nil,
                            size: DynamicTypeSize = .large, scheme: ColorScheme = .light) -> CGFloat {
        let style = ChatKitStyle.current
        let card = ChatThreadCard(density: .inline, time: "Letzte Antwort 14:02", name: name, count: 5) {
            ForEach(faces, id: \.id) { sender in
                ChatAvatar(sender: sender, size: style.metrics.summaryAvatar, mediaProvider: StillLoading())
            }
        }
        .dynamicTypeSize(size)
        .environment(\.colorScheme, scheme)
        let host = UIHostingController(rootView: card)
        return host.sizeThatFits(in: CGSize(width: 360, height: 1000)).height
    }

    func testTheCardIsAsTallWithNoFaceAsWithThree() {
        let none = cardHeight([])
        XCTAssertEqual(cardHeight([person("alex")]), none, accuracy: 0.01)
        XCTAssertEqual(cardHeight([person("chris"), person("bea"), person("alex")]), none, accuracy: 0.01)
    }

    func testAPictureThatIsStillLoadingTakesTheSamePlace() {
        let letters = cardHeight([person("chris"), person("bea"), person("alex")])
        let loading = cardHeight([person("chris", picture: true), person("bea", picture: true), person("alex", picture: true)])
        XCTAssertEqual(loading, letters, accuracy: 0.01)
    }

    func testLargerTextAndDarkModeKeepTheHeightWhenFacesCome() {
        for size in [DynamicTypeSize.xxxLarge, .accessibility3] {
            for scheme in [ColorScheme.light, .dark] {
                let none = cardHeight([], name: "Push kommt doppelt", size: size, scheme: scheme)
                let three = cardHeight([person("chris", picture: true), person("bea"), person("alex")],
                                       name: "Push kommt doppelt", size: size, scheme: scheme)
                XCTAssertEqual(three, none, accuracy: 0.01, "\(size) \(scheme)")
            }
        }
    }
}
