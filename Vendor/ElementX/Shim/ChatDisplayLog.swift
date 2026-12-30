//
// Copyright 2026 Philipp Solutions. SPDX-License-Identifier: AGPL-3.0-only
//
// **What the app writes down when a room shows no message** (hub#251): numbers about the list and the
// device, never a text, a name or an ID. It stays on the device. The reader sees it under Ich › Über die
// App and sends it from there, or nobody does.

import UIKit

/// How a room's list stood at one moment, in numbers.
public nonisolated struct ChatListNumbers: Equatable, Sendable {
    /// The room's own end, not the messages around one of them.
    public var isLive = true
    /// The room's first message is said to be loaded.
    public var startReached = false
    public var rows = 0
    /// The rows that are messages.
    public var messages = 0
    /// The rows the table holds a view for.
    public var built = 0
    public var contentHeight: CGFloat = 0
    /// The list is upside down: at the newest message it stands at minus the lower inset.
    public var offset: CGFloat = 0
    public var insetBelow: CGFloat = 0
    public var insetAbove: CGFloat = 0
    /// Where the list lies in the window, and which part of it the bars leave free.
    public var frame: ClosedRange<CGFloat>?
    public var free: ClosedRange<CGFloat>?
    public var alpha: CGFloat = 1

    public init() {}

    public var text: String {
        func points(_ value: CGFloat) -> String { value.isFinite ? String(Int(value.rounded())) : "?" }
        func range(_ value: ClosedRange<CGFloat>?) -> String { value.map { "\(points($0.lowerBound)) bis \(points($0.upperBound))" } ?? "keiner" }
        return [
            isLive ? "am Ende des Raums" : "um eine Nachricht herum",
            "Anfang erreicht: \(startReached ? "ja" : "nein")",
            "Zeilen \(rows), davon Nachrichten \(messages), aufgebaut \(built)",
            "Höhe \(points(contentHeight)), Stand \(points(offset))",
            "Rand unten \(points(insetBelow)), oben \(points(insetAbove))",
            "Platz \(range(frame)), frei \(range(free))",
            "Deckkraft \(String(format: "%.1f", alpha))",
        ].joined(separator: "; ")
    }
}

@MainActor
public final class ChatDisplayLog: ObservableObject {
    public static let shared = ChatDisplayLog(file: URL.applicationSupportDirectory.appendingPathComponent("display-log.txt"))
    /// So many lines are kept, the newest.
    public nonisolated static let limit = 50

    /// Oldest first.
    @Published public private(set) var lines: [String]
    private let file: URL
    private let reducesTransparency: @MainActor () -> Bool

    init(file: URL, reducesTransparency: @escaping @MainActor () -> Bool = { UIAccessibility.isReduceTransparencyEnabled }) {
        self.file = file
        self.reducesTransparency = reducesTransparency
        lines = (try? String(contentsOf: file, encoding: .utf8))?.split(separator: "\n").suffix(Self.limit).map(String.init) ?? []
    }

    public var text: String { lines.joined(separator: "\n") }

    func add(_ event: String, _ numbers: ChatListNumbers? = nil, at date: Date = .now) {
        let line = [Self.stamp(date), event, numbers?.text, device].compactMap { $0 }.joined(separator: "; ")
        lines = (lines + [line.replacingOccurrences(of: "\n", with: " ")]).suffix(Self.limit)
        try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? Data((text + "\n").utf8).write(to: file, options: .atomic)
    }

    private static func stamp(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss"
        return formatter.string(from: date)
    }

    /// The app, the system, the model, the text size and "Transparenz reduzieren", which once covered every
    /// message. No other accessibility setting: they are the reader's own business.
    private var device: String {
        var info = utsname()
        uname(&info)
        let model = withUnsafeBytes(of: &info.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        let app = Bundle.main.infoDictionary
        let size = UIApplication.shared.preferredContentSizeCategory.rawValue.replacingOccurrences(of: "UICTContentSizeCategory", with: "")
        return "App \(app?["CFBundleShortVersionString"] as? String ?? "?") (\(app?["CFBundleVersion"] as? String ?? "?")); "
            + "iOS \(UIDevice.current.systemVersion); \(model); Schrift \(size); "
            + "Transparenz reduziert: \(reducesTransparency() ? "ja" : "nein")"
    }
}
