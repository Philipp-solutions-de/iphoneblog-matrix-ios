import SwiftUI

/// A writer's name at the top of a timeline row, drawn as exactly one line at any moment.
///
/// Never animated. Element X wraps every row in an animation keyed on its delivery status
/// (TimelineStyler: `.animation(.elementDefault, value: adjustedDeliveryStatus)`). An own reply
/// goes from "sending" to "sent" in the same update in which its sender turns from the local
/// echo's fallback ("@neu") into the resolved display name, so SwiftUI cross-faded the two
/// texts: two names on top of each other for a moment (ios#456, TestFlight 933, iPad dark).
/// No transaction's animation reaches this text, and a new name replaces the old one at once.
public struct ChatSenderName: View {
    let name: String

    public init(_ name: String) { self.name = name }

    public var body: some View {
        Text(name)
            .contentTransition(.identity)
            .transaction { $0.animation = nil }
    }
}
