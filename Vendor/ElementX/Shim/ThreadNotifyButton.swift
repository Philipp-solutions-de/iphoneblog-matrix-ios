import SwiftUI

/// A thread's notifications in its menus (ios#418, hub#197): the entry says what a tap does. A
/// menu holds no switch, and with one text for both states ("Mitteilungen für diesen Thread" with a
/// check mark, a tester on the iPad, 2026-12-23) nobody could tell on from off. The same in the
/// thread menu (…, ThreadNameMenu) and in the Threads list's long press. Shared by the app and
/// ChatKit (project.yml), as ThreadRename is.
struct ThreadNotifyButton: View {
    /// Nil until the account's push rules are read: greyed out rather than wrong.
    let isOn: Bool?
    let set: (Bool) -> Void

    var body: some View {
        Button {
            if let isOn { set(!isOn) }
        } label: {
            Label(Self.title(isOn), systemImage: Self.symbol(isOn))
        }
        .disabled(isOn == nil)
        .accessibilityIdentifier("thread.notify")
    }

    static func title(_ isOn: Bool?) -> String {
        switch isOn {
        case true?: "Mitteilungen ausschalten"
        case false?: "Mitteilungen einschalten"
        case nil: "Mitteilungen für diesen Thread"
        }
    }

    static func symbol(_ isOn: Bool?) -> String { isOn == true ? "bell.slash" : "bell" }
}
