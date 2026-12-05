// The one place the composer meets the timeline (OwnChat/Timeline, two-base): which room or
// thread it writes into, the SDK timeline it sends through, and the reply or edit the
// long-press menu asked for (`OwnComposerIntent`).

import MatrixRustSDK

@MainActor
protocol ComposerTarget: AnyObject {
    var roomID: String { get }
    /// Set when the composer belongs to a thread; its timeline then sends into the thread.
    var threadRootEventID: String? { get }
    var sdkTimeline: Timeline? { get }
    /// The reply or edit is dropped: the timeline forgets it.
    func cancelComposerIntent()
    /// Sends the content as a new message, a reply or an edit, as the timeline's intent says;
    /// clears the intent and goes to the newest message. The one way text leaves the composer.
    func submit(_ content: RoomMessageEventContentWithoutRelation)
}

extension OwnTimeline: ComposerTarget {}
