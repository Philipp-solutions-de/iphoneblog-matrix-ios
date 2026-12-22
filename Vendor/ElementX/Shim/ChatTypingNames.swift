//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The names in the "schreibt …" line. Element X put the full ID there for someone without a
// display name, and for everyone as long as the member list was not loaded (hub#138). Here it
// is "@anna" until a name is known, and the name takes its place when the list arrives.

import Combine

nonisolated enum ChatTypingNames {
    /// A member's display name; nil without one, or while the member list is not loaded.
    typealias Lookup = (String) -> String?

    static func names(of userIDs: [String], displayName: Lookup) -> [String] {
        userIDs.map { UserIDText.name(displayName($0), userID: $0) }
    }

    /// The names of the people typing, anew when someone starts or stops and when the member
    /// list changes; nothing while they stay the same.
    static func publisher(typing: some Publisher<[String], Never>,
                          displayNames: some Publisher<Lookup, Never>) -> AnyPublisher<[String], Never> {
        typing.combineLatest(displayNames)
            .map { names(of: $0, displayName: $1) }
            .removeDuplicates()
            .eraseToAnyPublisher()
    }
}
