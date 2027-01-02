//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// A timeline cell shows one message after another as the table reuses it (ios#520). Element X
// gave every row a new identity (`.id(id)` in TimelineTableViewController), so SwiftUI threw the
// row's whole tree away and built it again for each message: about a fifth of the scroll's late
// frames (#171). Without that identity the tree updates in place, and so does its `@State`.
// State that belongs to one message (an opened details block, fetched link previews, a scan
// verdict) is kept per message instead: `@RowState` in place of `@State`, or `ItemKeyed` where an
// async task writes for the message it started for. A row reads the message it
// shows from `\.timelineRowID`, which RoomTimelineItemView sets.

import SwiftUI

/// A value that belongs to one key: read for another key, it is the initial value again.
nonisolated struct ItemKeyed<Value> {
    let initial: Value
    private var key: AnyHashable?
    private var stored: Value

    init(_ initial: Value) {
        self.initial = initial
        stored = initial
    }

    subscript(key: AnyHashable?) -> Value {
        get { key == self.key ? stored : initial }
        set {
            self.key = key
            stored = newValue
        }
    }
}

extension EnvironmentValues {
    /// The message the timeline row shows; nil outside a timeline row.
    @Entry var timelineRowID: AnyHashable?
}

/// `@State` that starts again from its initial value when the row shows another message.
/// Outside a timeline row it is plain `@State`.
@propertyWrapper
struct RowState<Value>: DynamicProperty {
    @Environment(\.timelineRowID) private var rowID
    @State private var storage: ItemKeyed<Value>

    init(wrappedValue: Value) {
        _storage = State(initialValue: ItemKeyed(wrappedValue))
    }

    var wrappedValue: Value {
        get { storage[rowID] }
        nonmutating set { storage[rowID] = newValue }
    }

    var projectedValue: Binding<Value> {
        Binding(get: { wrappedValue }, set: { wrappedValue = $0 })
    }
}
