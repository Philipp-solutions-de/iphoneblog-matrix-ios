import SwiftUI
import UIKit

/// Every visual value of the app in one place: colours, type, spacing, sizes.
/// Feedback rounds change this file; screens only name what they mean (`Theme.ink`,
/// `Theme.Font.rowTitle`, `Theme.Space.row`). Values follow the approved design previews
/// ("iphoneblog App Entwürfe", Thorsten 2026-11-15: "Build that"), light and dark.
enum Theme {
    // MARK: Colours (light / dark)

    // **The #one tint**, retired (Thorsten, 2026-12-04: "zu viel rot"): inside the #one tab the
    // teals stay teal; the #one red is only the tab's title "#one" and its tab in the tab bar.
    // Until 2026-12-04 every teal turned red there (decided 2026-11-20);
    // the trait stays, so the switch is one line.

    // **The four brand colours** (ios#464, Thorsten 2026-12-18: "Colors are defined in the
    // iphoneblog design system"): teal #149791 light / #1B9791 dark for everything, red #DA505A
    // light / #EB686E dark for #one only, as on the website and in the web chat. Any other teal
    // or red is a bug (BrandColoursTests). Text on a filled teal or red is white, as the design
    // system says; the darker shades for white text (#0F7D78, #C4434A) are gone.
    static let brandTeal: (light: UInt32, dark: UInt32) = (0x149791, 0x1B9791)
    static let brandRed: (light: UInt32, dark: UInt32) = (0xDA505A, 0xEB686E)

    /// Buttons, links, the selected tab.
    static let teal = brand(brandTeal)
    /// The blog's teal for titles and small accents: the same teal.
    static let tealBright = brand(brandTeal)
    /// Filled buttons (white text on it).
    static let button = brand(brandTeal)
    /// Unread badges on the tabs and a mention of you: white on the teal.
    static let badge = brand(brandTeal)
    /// The bot marks ("Bot" pill, a bot's name): teal everywhere, inside #one too (Thorsten,
    /// 2026-11-20).
    static let bot = dynamic(light: brandTeal.light, dark: brandTeal.dark)
    /// Soft teal behind a mention and the Diskussion chip.
    static let tealSoft = dynamic(light: 0xE3F2F1, dark: 0x16302F, oneLight: 0xFDECED, oneDark: 0x2E1819)
    /// The colour rule (Thorsten, 2026-11-16): teal (the blog's $linkcolor #149791) is the colour
    /// of all content: links, the active tab, unread badges and dots, reply counts, mentions,
    /// default avatars. Coral (the blog's $goldcolor #eb686e) marks only what belongs to #one,
    /// sign-in included: the Anmelden buttons, the #one-Chat lock, #one hints and upgrade
    /// links. `coral` for marks, `coralText` for coral words, `coralButton` for filled buttons.
    /// All three are the brand red since ios#464.
    static let coral = dynamic(light: brandRed.light, dark: brandRed.dark)
    static let coralText = coral
    static let coralButton = coral
    static let coralSoft = dynamic(light: 0xFDECED, dark: 0x2E1819)
    /// The green dot at a person who is active right now, and the words for it (hub#237): green and
    /// nothing else is, so it never looks like the red marks for something new.
    static let active = dynamic(light: 0x2AA24A, dark: 0x3CCB64)
    static let activeText = dynamic(light: 0x1D7A37, dark: 0x3CCB64)
    /// The #one tab's own red (#306, decided 2026-12-09: no teal on that tab): the
    /// highlight behind rooms with new posts, their counts, the tab's badge in the tab bar, the
    /// Videos list's top lines (#302). The brand red (#DA505A light, #EB686E dark).
    static let oneAccent = coral
    /// The #one red of design C3 (ios#460, Thorsten 2026-12-18): the "#one" title, the dot for
    /// news and the mention bubble. #DA505A light (white on it 4.0:1), the blog's #EB686E dark.
    static let oneRed = dynamic(light: 0xDA505A, dark: 0xEB686E)
    /// An article's headline where the app draws it (the comments page): the #one red for a
    /// #one article, as its page on the site draws it since #451, teal for every other
    /// (ios#486). Whether it is #one: `EpisodesModel.isOneArticle`.
    static func articleHeadline(isOne: Bool) -> Color { isOne ? oneRed : tealBright }
    /// Behind a room tile with new posts on the #one hub: a breath of the #one red.
    static let oneHighlight = coralSoft
    /// #one's colour rules (Kyrios, 2026-12-05, after Alex O.'s proposal): red only for the
    /// "#one" heading, the one tab's icon and the Cover Flow (videos and podcasts); room signs,
    /// room icons and the videos button teal; every count and badge teal; buttons such as
    /// "Anmelden" and "Senden" neutral, this grey with white on it (light 11:1, dark 5.7:1).
    static let neutralButton = dynamic(light: 0x3A3A3A, dark: 0x5C5C5C)
    /// The #one room bar's other rooms (Thorsten, 2026-12-06, after Apple Mail's tabs: lighter
    /// than the line, clearly visible on the page): iOS's systemGray5.
    static let roomPill = dynamic(light: 0xE5E5EA, dark: 0x2C2C2E)
    /// The open room's pill: the app's teal, not the #one red (Thorsten, 2026-12-06, a deliberate
    /// exception for the pills), white text on it.
    static let roomPillOpen = badge
    /// An unread mention's row: a breath of teal.
    static let unread = dynamic(light: 0xF0F8F7, dark: 0x142221, oneLight: 0xFDF3F3, oneDark: 0x241617)

    /// Text: headings and names, body, quiet.
    static let ink = dynamic(light: 0x111111, dark: 0xECECEC)
    static let ink2 = dynamic(light: 0x333333, dark: 0xC4C4C4)
    static let ink3 = dynamic(light: 0x6E6E6E, dark: 0x8A8A8A)

    /// Page, input fields and panels, hairlines.
    /// Dark: #111 on the iPhone; on the iPad the system's card grey, as our lists and Element's
    /// conversation are cards on the grouped black there (WideListDetail, WideCard).
    static let background = Color(uiColor: UIColor { traits in
        guard traits.userInterfaceStyle == .dark else { return UIColor(hex: 0xFFFFFF) }
        return LayoutMode.onPad ? UIColor(hex: 0x1C1C1E) : UIColor(hex: 0x111111)
    })
    static let surface = dynamic(light: 0xF6F6F6, dark: 0x1C1C1C)
    static let panel = dynamic(light: 0xF7F7F7, dark: 0x1B1B1B)
    static let line = dynamic(light: 0xE4E4E4, dark: 0x2A2A2A)
    /// Settings: the grouped page and its cells.
    static let group = dynamic(light: 0xF2F2F4, dark: 0x111111)
    static let cell = dynamic(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// The tab bar.
    static let tabBar = dynamic(light: 0xFAFAFA, dark: 0x1A1A1A)

    /// Initials avatars: one colour per name, always the same. The brand teal and greys only
    /// (the colour rule above, ios#464: no other teal); white initials on each.
    static let avatarColors: [Color] = [brand(brandTeal)]
        + [(0x5C6B6A, 0x6E5E5F), (0x4F5A5C, 0x5E5455), (0x646464, 0x646464)]
        .map { dynamic(light: $0.0, dark: $0.0, oneLight: $0.1, oneDark: $0.1) }

    // MARK: Type (system font throughout)

    enum Font {
        static let screenTitle = SwiftUI.Font.system(size: 30, weight: .semibold)
        /// A tab's name in its navigation bar (TabTitleLabel, #200).
        static let tabTitle = SwiftUI.Font.system(size: 34, weight: .bold)
        /// "#one" in design C3 (ios#460): 20 % lighter than 800, weight 640 (UIKit 0.34, between
        /// semibold 0.3 and bold 0.4).
        static let oneTitle = SwiftUI.Font(UIFont.systemFont(ofSize: 34, weight: UIFont.Weight(rawValue: 0.34)))
        static let signInTitle = SwiftUI.Font.system(size: 30, weight: .semibold)
        /// "DISKUSSION", "MITTEILUNGEN": small capitals over a group.
        static let overline = SwiftUI.Font.system(size: 13, weight: .semibold)
        static let rowTitle = SwiftUI.Font.system(size: 16)
        static let name = SwiftUI.Font.system(size: 15, weight: .semibold)
        static let time = SwiftUI.Font.system(size: 13)
        static let body = SwiftUI.Font.system(size: 16)
        static let reading = SwiftUI.Font.system(size: 17)
        static let footnote = SwiftUI.Font.system(size: 14)
        static let badge = SwiftUI.Font.system(size: 11, weight: .bold)
        static let button = SwiftUI.Font.system(size: 17, weight: .semibold)
    }

    // MARK: Spacing and sizes

    enum Space {
        static let page: CGFloat = 18
        static let row: CGFloat = 12
        static let rowGap: CGFloat = 11
        static let section: CGFloat = 16
    }

    enum Size {
        static let avatar: CGFloat = 34
        static let chatAvatar: CGFloat = 36
        /// Every person's picture is a squircle (Philip, 2026-11-18): a rounded square with
        /// continuous corners, the radius this share of its side, close to an app icon. The web
        /// uses the same share (border-radius: 22.5%). Room icons keep their own shape.
        static let avatarCornerFraction: CGFloat = 0.225
        static let profileAvatar: CGFloat = 58
        static let signInLogo: CGFloat = 96
        static let unreadDot: CGFloat = 9
        static let buttonHeight: CGFloat = 50
        static let smallButtonHeight: CGFloat = 44
        static let corner: CGFloat = 14
        static let panelCorner: CGFloat = 18
        static let groupCorner: CGFloat = 12
        static let lockCircle: CGFloat = 76
    }

    // MARK: Helpers

    /// A brand teal with the brand red as its #one variant (the #one tint is off, see `dynamic`).
    private static func brand(_ colour: (light: UInt32, dark: UInt32)) -> Color {
        dynamic(light: colour.light, dark: colour.dark, oneLight: brandRed.light, oneDark: brandRed.dark)
    }

    private static func dynamic(light: UInt32, dark: UInt32) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? UIColor(hex: dark) : UIColor(hex: light) })
    }

    /// A colour with its #one variant: the trait decides, so SwiftUI and the UIKit parts of the
    /// conversation views (ChatKitTheme hands them UIColors made from these) agree.
    private static func dynamic(light: UInt32, dark: UInt32, oneLight: UInt32, oneDark: UInt32) -> Color {
        Color(uiColor: UIColor { traits in
            let isDark = traits.userInterfaceStyle == .dark
            // Off since 2026-12-04 (Thorsten: "zu viel rot … nur #one in der Überschrift rot und
            // in der Navbar, ansonsten das normale iPhoneBlog-Teal im #one-Bereich"): the #one tab
            // is teal like the rest; red is only its title and its tab.
            _ = traits[OneTintTrait.self]
            return UIColor(hex: isDark ? dark : light)
        })
    }
}

/// True inside the #one tab: Theme's teals turn the #one red there (Theme, "The #one tint").
/// A UIKit trait bridged to SwiftUI's environment, so one `.environment(\.oneTint, true)`
/// reaches SwiftUI views, UIKit views and the colours both resolve.
struct OneTintTrait: UITraitDefinition {
    static let defaultValue = false
    static let affectsColorAppearance = true
    static let name = "OneTint"
}

private struct OneTintKey: UITraitBridgedEnvironmentKey {
    static let defaultValue = false
    static func read(from traitCollection: UITraitCollection) -> Bool { traitCollection[OneTintTrait.self] }
    static func write(to mutableTraits: inout UIMutableTraits, value: Bool) { mutableTraits[OneTintTrait.self] = value }
}

extension EnvironmentValues {
    var oneTint: Bool {
        get { self[OneTintKey.self] }
        set { self[OneTintKey.self] = newValue }
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(red: CGFloat((hex >> 16) & 0xFF) / 255, green: CGFloat((hex >> 8) & 0xFF) / 255,
                  blue: CGFloat(hex & 0xFF) / 255, alpha: 1)
    }
}

extension Color {
    init(hex: UInt32) { self.init(uiColor: UIColor(hex: hex)) }
}

/// The cards and grouped sections (Ich's groups and profile, the #one hub's tiles): the iOS
/// Settings app's grouped section, continuous corners (a squircle) at the system's radius, about
/// 26 pt on iOS 26 and 10 pt before (#315).
enum CardShape {
    static var radius: CGFloat {
        if #available(iOS 26, *) { return 26 }
        return 10
    }

    static var shape: RoundedRectangle { RoundedRectangle(cornerRadius: radius, style: .continuous) }
}

/// The shape of a person's picture or initials, at any size (Theme.Size.avatarCornerFraction).
enum AvatarShape {
    static func of(_ size: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: size * Theme.Size.avatarCornerFraction, style: .continuous)
    }
}

/// The Cover Flow's accent: red there (Kyrios, 2026-12-05: "Cover Flow: rot"), teal wherever the
/// same posters show elsewhere (the list, the episode page).
private struct EpisodeAccentKey: EnvironmentKey {
    static let defaultValue = Theme.teal
}

private struct EpisodeAccentSoftKey: EnvironmentKey {
    static let defaultValue = Theme.tealSoft
}

extension EnvironmentValues {
    var episodeAccent: Color {
        get { self[EpisodeAccentKey.self] }
        set { self[EpisodeAccentKey.self] = newValue }
    }

    var episodeAccentSoft: Color {
        get { self[EpisodeAccentSoftKey.self] }
        set { self[EpisodeAccentSoftKey.self] = newValue }
    }
}
