import SafariServices
import SwiftUI

/// Initials on a colour that stays the same for the same name, in the avatar squircle.
struct InitialsAvatar: View {
    let name: String
    var size: CGFloat = Theme.Size.avatar

    var body: some View {
        let initials = name.split(separator: " ").prefix(2).compactMap(\.first).map(String.init).joined().uppercased()
        let index = abs(name.unicodeScalars.reduce(0) { $0 &+ Int($1.value) }) % Theme.avatarColors.count
        Text(initials.isEmpty ? "?" : initials)
            .font(.system(size: size * 0.37, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Theme.avatarColors[index], in: AvatarShape.of(size))
            .accessibilityHidden(true)
    }
}

/// A tab's name on the left in the navigation bar, the same on four tabs (#200, variant B,
/// Thorsten 2026-12-07; Blog keeps its centred logo): it stays put while the page scrolls, the
/// tab's buttons sit on the right. Only "#one" is red; the others are ink.
struct TabTitleLabel: View {
    let text: String
    /// `tab.title.<id>` for the UI tests.
    let id: String
    var color: Color = Theme.ink
    var body: some View {
        Text(text)
            .font(Theme.Font.tabTitle)
            // iPad: in from the edge, as the cards' titles; at the edge "Ich" stood outside its
            // sheet (Thorsten, 2026-12-10).
            // The iPad, not the size class: the Ich sheet reports a compact width.
            .padding(.leading, UIDevice.current.userInterfaceIdiom == .pad ? 12 : 0)
            .foregroundStyle(color)
            .accessibilityAddTraits(.isHeader)
            .accessibilityIdentifier("tab.title.\(id)")
            .fixedSize()
    }
}

extension View {
    /// The root screen of a tab: its name on the left in the bar (TabTitleLabel), and the same
    /// name as the navigation title, so the next screen's back button says it.
    func tabTitle(_ text: String, id: String) -> some View {
        modifier(TabTitleBar(text: text, id: id))
    }
}

private struct TabTitleBar: ViewModifier {
    let text: String
    let id: String

    func body(content: Content) -> some View {
        content
            .navigationTitle(text)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                // A title, not a button: no glass capsule behind it (iOS 26).
                if #available(iOS 26.0, *) {
                    ToolbarItem(placement: .topBarLeading) { TabTitleLabel(text: text, id: id) }.sharedBackgroundVisibility(.hidden)
                } else {
                    ToolbarItem(placement: .topBarLeading) { TabTitleLabel(text: text, id: id) }
                }
                // Keeps the system's small centred title out of the bar.
                ToolbarItem(placement: .principal) { Color.clear.frame(width: 1, height: 1).accessibilityHidden(true) }
            }
    }
}

/// Small capitals above a group ("MITTEILUNGEN", "KONTO").
struct GroupHeader: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text.uppercased())
            .font(Theme.Font.overline)
            .tracking(0.4)
            .foregroundStyle(Theme.ink3)
            .padding(.horizontal, Theme.Space.page + 14)
            .padding(.top, 22)
            .padding(.bottom, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// A rounded group of settings rows with hairlines between them.
struct SettingsGroup<Content: View>: View {
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content()) { rows in
                ForEach(Array(rows.enumerated()), id: \.offset) { index, row in
                    row
                    if index < rows.count - 1 {
                        Divider().overlay(Theme.line).padding(.leading, 16)
                    }
                }
            }
        }
        .background(Theme.cell, in: RoundedRectangle(cornerRadius: Theme.Size.groupCorner))
        .padding(.horizontal, Theme.Space.page)
    }
}

/// One settings row: label left, value or accessory right, at least 48 pt tall.
struct SettingsRow<Accessory: View>: View {
    let label: String
    var labelColor: Color = Theme.ink
    /// A grey second line under the label: what the switch does, or what a page holds.
    var detail: String? = nil
    @ViewBuilder var accessory: () -> Accessory

    var body: some View {
        HStack {
            VStack(alignment: .leading, spacing: 1) {
                Text(label).font(.system(size: 16)).foregroundStyle(labelColor)
                if let detail {
                    Text(detail).font(.system(size: 13)).foregroundStyle(Theme.ink3)
                }
            }
            .padding(.vertical, detail == nil ? 0 : 8)
            Spacer()
            accessory()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }
}

extension SettingsRow where Accessory == EmptyView {
    init(label: String, labelColor: Color = Theme.ink, detail: String? = nil) {
        self.init(label: label, labelColor: labelColor, detail: detail) { EmptyView() }
    }
}

/// A row that opens a page: label and a chevron or an arrow out.
struct LinkRow: View {
    let label: String
    var external = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRow(label: label) {
                Image(systemName: external ? "arrow.up.right" : "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.ink3)
            }
        }
        .buttonStyle(.plain)
    }
}

extension URL: @retroactive Identifiable {
    public var id: String { absoluteString }
}

/// In-app Safari for the account, privacy and #one pages.
struct SafariView: UIViewControllerRepresentable {
    let url: URL

    func makeUIViewController(context: Context) -> SFSafariViewController {
        let controller = SFSafariViewController(url: url)
        controller.preferredControlTintColor = UIColor(Theme.teal)
        return controller
    }

    func updateUIViewController(_ controller: SFSafariViewController, context: Context) { }
}

extension Bundle {
    var buildNumber: String {
        object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "0"
    }
}
