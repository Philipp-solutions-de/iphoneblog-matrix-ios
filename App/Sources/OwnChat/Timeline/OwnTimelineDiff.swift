// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import Foundation
import MatrixRustSDK
import OSLog

/// The SDK's `TimelineDiff` with our values in it. The listener maps every SDK item once, on its
/// own thread; the main actor only applies the result. Generic, so the tests apply diffs to
/// plain values (OwnTimelineDiffTests).
enum OwnTimelineDiff<Item> {
    case append([Item])
    case clear
    case pushFront(Item)
    case pushBack(Item)
    case popFront
    case popBack
    case insert(Int, Item)
    case set(Int, Item)
    case remove(Int)
    case truncate(Int)
    case reset([Item])
}

extension OwnTimelineDiff where Item == OwnTimelineItem {
    nonisolated init(_ diff: TimelineDiff, ownUserID: String) {
        let make = { (item: TimelineItem) in OwnTimelineItem.make(item, ownUserID: ownUserID) }
        switch diff {
        case .append(let values): self = .append(values.map(make))
        case .clear: self = .clear
        case .pushFront(let value): self = .pushFront(make(value))
        case .pushBack(let value): self = .pushBack(make(value))
        case .popFront: self = .popFront
        case .popBack: self = .popBack
        case .insert(let index, let value): self = .insert(Int(index), make(value))
        case .set(let index, let value): self = .set(Int(index), make(value))
        case .remove(let index): self = .remove(Int(index))
        case .truncate(let length): self = .truncate(Int(length))
        case .reset(let values): self = .reset(values.map(make))
        }
    }
}

extension Array {
    /// Applies one diff, in the SDK's order. An index out of range is logged and skipped, never a
    /// crash: the next reset brings the list back in step.
    /// Returns false when a diff did not fit.
    @discardableResult
    mutating func apply(_ diff: OwnTimelineDiff<Element>) -> Bool {
        switch diff {
        case .append(let values): append(contentsOf: values)
        case .clear: removeAll()
        case .pushFront(let value): insert(value, at: 0)
        case .pushBack(let value): append(value)
        case .popFront:
            guard !isEmpty else { return Self.misfit("popFront on an empty list") }
            removeFirst()
        case .popBack:
            guard !isEmpty else { return Self.misfit("popBack on an empty list") }
            removeLast()
        case .insert(let index, let value):
            guard index >= 0, index <= count else { return Self.misfit("insert at \(index) of \(count)") }
            insert(value, at: index)
        case .set(let index, let value):
            guard indices.contains(index) else { return Self.misfit("set at \(index) of \(count)") }
            self[index] = value
        case .remove(let index):
            guard indices.contains(index) else { return Self.misfit("remove at \(index) of \(count)") }
            remove(at: index)
        case .truncate(let length):
            guard length >= 0 else { return Self.misfit("truncate to \(length)") }
            if length < count { removeSubrange(length...) }
        case .reset(let values): self = values
        }
        return true
    }

    private static func misfit(_ what: String) -> Bool {
        Logger(subsystem: Brand.bundleID, category: "ownchat").error("timeline diff skipped: \(what, privacy: .public)")
        return false
    }
}

#endif
