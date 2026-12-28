//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// The green dot at a person's picture: active right now (hub#237). Who is, the app says
// (App/Sources/Active/ActivePeople.swift); here is what the pictures show of it.
//
// **A dot that comes or goes is drawn alone.** Each person is an observed object of their own, and only
// the small views below read it: no row, no list and no model hears of a change. They lie over the
// picture or the name and take no room, so no row changes its height.

import SwiftUI

@MainActor
public final class ChatActive {
    public static let shared = ChatActive()

    @MainActor @Observable
    public final class Person {
        public fileprivate(set) var isActive = false
    }

    public static let spoken = "gerade aktiv"

    private var people: [String: Person] = [:]
    public private(set) var userIDs: Set<String> = []

    public init() {}

    public func person(_ userID: String) -> Person {
        if let person = people[userID] { return person }
        let person = Person()
        person.isActive = userIDs.contains(userID)
        people[userID] = person
        return person
    }

    /// Everybody who is active now. Only those who came or went are touched.
    public func show(_ userIDs: Set<String>) {
        let changed = self.userIDs.symmetricDifference(userIDs)
        self.userIDs = userIDs
        for userID in changed { people[userID]?.isActive = userIDs.contains(userID) }
    }
}

/// The dot itself, with a rim in the ground's colour; nothing for someone who is not active, nor for an
/// author imported from Slack, whose badge sits in that corner and who is never here.
private struct ActiveDot: View {
    let userID: String
    let size: CGFloat
    let ground: Color

    var body: some View {
        if !ImportedAuthor.isImported(userID), ChatActive.shared.person(userID).isActive {
            let dot = max(9, (size * 0.29).rounded()), rim: CGFloat = size > 60 ? 3.5 : 2.5
            Circle().fill(ChatKitStyle.current.colors.active)
                .frame(width: dot, height: dot)
                .padding(rim)
                .background(ground, in: Circle())
                .offset(x: dot * 0.32 + rim, y: dot * 0.32 + rim)
                .accessibilityHidden(true)
        }
    }
}

/// "Anna, gerade aktiv", for VoiceOver at a message, whose own words come from elsewhere.
private struct ActiveWord: View {
    let userID: String
    let name: String

    var body: some View {
        if ChatActive.shared.person(userID).isActive {
            Color.clear.accessibilityElement().accessibilityLabel("\(name), \(ChatActive.spoken)").accessibilityIdentifier("row.active")
        }
    }
}

private struct ActiveValue: ViewModifier {
    let userID: String

    func body(content: Content) -> some View {
        content.accessibilityValue(ChatActive.shared.person(userID).isActive ? ChatActive.spoken : "")
    }
}

public extension View {
    /// The green dot at the bottom right of this person's picture. `ground`: what lies behind the picture.
    func activeDot(_ userID: String, size: CGFloat, on ground: Color) -> some View {
        overlay(alignment: .bottomTrailing) { ActiveDot(userID: userID, size: size, ground: ground) }
    }

    /// VoiceOver reads "Anna, gerade aktiv" at this name while it is true.
    func activeWord(_ userID: String, name: String) -> some View { overlay { ActiveWord(userID: userID, name: name) } }

    /// "gerade aktiv" as the value of an element that has none of its own.
    func activeValue(_ userID: String) -> some View { modifier(ActiveValue(userID: userID)) }
}
