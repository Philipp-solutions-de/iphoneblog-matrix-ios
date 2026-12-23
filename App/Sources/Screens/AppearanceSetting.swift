import SwiftUI
import UIKit

/// Darstellung on Ich (2026-12-07, #231): Hell, Dunkel or Automatisch (the system's, the
/// default), kept on this device. Every Theme colour has a light and a dark value, so the choice
/// is one trait: it is set on every window (`overrideUserInterfaceStyle`), which reaches SwiftUI,
/// the UIKit-hosted Element X screens, sheets and the blog's web views at once, without a relaunch.
enum AppAppearance: String, CaseIterable, Identifiable {
    case light, dark, system

    static let key = "appearance"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .light: "Hell"
        case .dark: "Dunkel"
        case .system: "Automatisch"
        }
    }

    var style: UIUserInterfaceStyle {
        switch self {
        case .light: .light
        case .dark: .dark
        case .system: .unspecified
        }
    }

    /// The stored choice; Automatisch when none is stored or the value is unknown.
    static func stored(in defaults: UserDefaults = .standard) -> AppAppearance {
        defaults.string(forKey: key).flatMap(AppAppearance.init(rawValue:)) ?? .system
    }

    /// What the windows show: the screenshot runs' IPHONEBLOG_APPEARANCE (debug builds) wins over
    /// the stored choice.
    @MainActor static var effective: AppAppearance {
        #if DEBUG
        switch TestSwitches.value("IPHONEBLOG_APPEARANCE") {
        case "dark": return .dark
        case "light": return .light
        default: break
        }
        #endif
        return stored()
    }

    /// Sets the choice on every window of every scene: the app's, the frame-rate overlay's and a
    /// full-screen player's.
    @MainActor static func apply() {
        let style = effective.style
        for scene in UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene }) {
            for window in scene.windows where window.overrideUserInterfaceStyle != style {
                window.overrideUserInterfaceStyle = style
            }
        }
    }

    /// Windows that appear later (the first one at launch, a player's) get the choice too.
    @MainActor static func watchNewWindows() {
        NotificationCenter.default.addObserver(forName: UIWindow.didBecomeVisibleNotification, object: nil, queue: .main) { note in
            guard let window = note.object as? UIWindow else { return }
            MainActor.assumeIsolated {
                let style = effective.style
                if window.overrideUserInterfaceStyle != style { window.overrideUserInterfaceStyle = style }
            }
        }
    }
}

/// The Darstellung row on Ich.
struct AppearanceRow: View {
    @AppStorage(AppAppearance.key) private var appearance = AppAppearance.system

    var body: some View {
        MenuSettingRow(title: "Darstellung", icon: "circle.lefthalf.filled", identifier: "me.appearance",
                       selection: $appearance, label: \.label)
            .onChange(of: appearance) { AppAppearance.apply() }
    }
}

/// A setting on Ich with a few choices: an icon like the page rows beside it, and an inline menu.
struct MenuSettingRow<Choice: CaseIterable & Identifiable & Hashable>: View where Choice.AllCases: RandomAccessCollection {
    let title: String
    let icon: String
    let identifier: String
    @Binding var selection: Choice
    let label: (Choice) -> String

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 15))
                .foregroundStyle(Theme.teal)
                .frame(width: 28, height: 28)
                .background(Theme.tealSoft, in: RoundedRectangle(cornerRadius: 7))
                .accessibilityHidden(true)
            Text(title).font(.system(size: 16)).foregroundStyle(Theme.ink)
                .accessibilityHidden(true)
            Spacer(minLength: 8)
            // A menu with a picker inside, not a menu-style picker: that one reads its title twice
            // to VoiceOver ("Darstellung, Darstellung").
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(Choice.allCases) { Text(label($0)).tag($0) }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 4) {
                    Text(label(selection)).font(.system(size: 15))
                    Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Theme.ink3)
                .padding(.horizontal, 10)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .accessibilityLabel(title)
            .accessibilityValue(label(selection))
            .accessibilityIdentifier(identifier)
        }
        .padding(.leading, 16)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .frame(minHeight: 56)
    }
}
