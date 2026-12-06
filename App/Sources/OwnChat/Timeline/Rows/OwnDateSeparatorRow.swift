// #two: only with the compiler flag TWO (docs/two.md).
#if TWO
import SwiftUI

/// The day between two messages: "Heute", "Gestern", else the date.
struct OwnDateSeparatorRow: View {
    let date: Date

    var body: some View {
        HStack(spacing: 10) {
            line
            Text(Self.label(date, now: .now))
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(Theme.ink3)
                .fixedSize()
            line
        }
        .padding(.horizontal, Theme.Space.page)
        .padding(.top, 16)
        .padding(.bottom, 4)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier("two.dateSeparator")
    }

    private var line: some View { Rectangle().fill(Theme.line).frame(height: 1) }

    static func label(_ date: Date, now: Date, calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) { return "Heute" }
        if let yesterday = calendar.date(byAdding: .day, value: -1, to: now), calendar.isDate(date, inSameDayAs: yesterday) {
            return "Gestern"
        }
        let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
        let style = Date.FormatStyle(date: .complete, time: .omitted, locale: Locale(identifier: "de_DE"))
        return sameYear
            ? date.formatted(.dateTime.weekday(.wide).day().month(.wide).locale(Locale(identifier: "de_DE")))
            : date.formatted(style)
    }
}

#endif
