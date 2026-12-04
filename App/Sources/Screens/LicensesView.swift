import SwiftUI

/// Lizenzen under Ich: the app's licence (AGPL-3.0), the notices of what it contains and the
/// way to the source code. The app carries Element X code under AGPL-3.0, so a user must be
/// able to read the licence and reach the source (Thorsten, 2026-12-04). Offline: the texts are
/// the repository's `LICENSE` and `NOTICE`, bundled as they are (project.yml), not copied here.
struct LicensesView: View {
    static let sourceURL = URL(string: "https://github.com/Philipp-solutions-de/iphoneblog-matrix-ios")!

    private let notice = LicenseText.paragraphs(LicenseText.bundled("NOTICE"))
    private let license = LicenseText.paragraphs(LicenseText.bundled("LICENSE"))

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                Text("\(Brand.appName) ist freie Software unter der GNU Affero General Public License, Version 3. Den Quellcode gibt es öffentlich.")
                    .font(Theme.Font.body)
                    .foregroundStyle(Theme.ink)
                    .padding(.horizontal, Theme.Space.page)
                    .padding(.top, 12)
                    .padding(.bottom, 14)
                SettingsGroup {
                    Link(destination: Self.sourceURL) {
                        SettingsRow(label: "Quellcode auf GitHub") {
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.ink3)
                        }
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("licenses.source")
                }

                GroupHeader("Hinweise")
                section(notice, id: "licenses.notice")
                GroupHeader("Lizenz: GNU AGPL 3.0")
                section(license, id: "licenses.license")
                Color.clear.frame(height: 30)
            }
        }
        .background(Theme.group)
        .navigationTitle("Lizenzen")
        .navigationBarTitleDisplayMode(.inline)
    }

    /// The paragraphs one by one, so the long licence lays out lazily. Each row's id names its
    /// section: two ForEach by bare offset in one LazyVStack mixed up their rows.
    private func section(_ paragraphs: [String], id: String) -> some View {
        ForEach(paragraphs.indices.map { (key: "\(id).\($0)", index: $0) }, id: \.key) { row in
            let index = row.index, paragraph = paragraphs[row.index]
            Text(paragraph)
                .font(.system(size: 13))
                .foregroundStyle(Theme.ink2)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, Theme.Space.page + 14)
                .padding(.bottom, 10)
                .accessibilityIdentifier(index == 0 ? id : row.key)
        }
    }
}

/// Licence texts from the bundle, unwrapped for a narrow screen.
enum LicenseText {
    /// A bundled text file without extension, e.g. "LICENSE"; empty if it is missing.
    static func bundled(_ name: String, in bundle: Bundle = .main) -> String {
        guard let url = bundle.url(forResource: name, withExtension: nil) else { return "" }
        return (try? String(contentsOf: url, encoding: .utf8)) ?? ""
    }

    /// The files are wrapped at 80 to 90 columns, which breaks lines mid-sentence on a phone.
    /// Paragraphs are split at blank lines; inside one, lines are joined with a space, except
    /// after a line ending in ":" (NOTICE's lists start there).
    static func paragraphs(_ text: String) -> [String] {
        var result: [String] = []
        var current = ""
        func flush() {
            if !current.isEmpty { result.append(current) }
            current = ""
        }
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }
            if current.isEmpty {
                current = line
            } else if current.hasSuffix(":") {
                current += "\n" + line
            } else {
                current += " " + line
            }
        }
        flush()
        return result
    }
}
