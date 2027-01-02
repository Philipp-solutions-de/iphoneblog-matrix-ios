import CoreGraphics

/// Where a room's loading sign stands while its first messages load (hub#151).
///
/// Element X draws it as the timeline's oldest row. A room with nothing on screen yet, or only the
/// newest message or two, is filled from the bottom, so the sign sat right above the composer,
/// where nobody looked for it. Until the messages fill half the room it stands in the middle of
/// the part that is still empty (`TimelineTableViewController.updateFirstPageSign`); after that
/// the row above the oldest message shows it again, where the reader scrolls to.
public enum ChatFirstPage {
    /// The sign's centre, or nil when the row shows it or nothing more is to come.
    /// - Parameters:
    ///   - top: the visible part's top edge, under a bar floating over the timeline.
    ///   - bottom: its bottom edge, the composer's top.
    ///   - contentHeight: the height of the rows, without the loading row.
    ///   - endReached: the room's first message is loaded.
    public nonisolated static func signCenter(top: CGFloat, bottom: CGFloat, contentHeight: CGFloat, endReached: Bool) -> CGFloat? {
        guard !endReached, bottom > top, contentHeight < (bottom - top) / 2 else { return nil }
        return (top + bottom - contentHeight) / 2
    }
}
