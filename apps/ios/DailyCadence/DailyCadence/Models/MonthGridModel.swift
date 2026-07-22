import Foundation

/// Pure month-grid math for the Calendar tab. Everything takes an
/// explicit `Calendar` so tests pin locale-dependent behavior (first
/// weekday, month lengths) without touching device settings.
enum MonthGridModel {

    /// Start-of-day of the 1st of the month containing `date`.
    static func monthStart(containing date: Date, calendar: Calendar) -> Date {
        let comps = calendar.dateComponents([.year, .month], from: date)
        return calendar.date(from: comps) ?? calendar.startOfDay(for: date)
    }

    /// Grid cells for the month containing `date`: leading `nil`s to
    /// align the 1st under its weekday column (respecting
    /// `calendar.firstWeekday`), one `Date` per day, trailing `nil`s to
    /// pad the final row. Count is always a multiple of 7.
    static func cells(forMonthContaining date: Date, calendar: Calendar) -> [Date?] {
        let start = monthStart(containing: date, calendar: calendar)
        guard let dayRange = calendar.range(of: .day, in: .month, for: start) else { return [] }

        let firstWeekday = calendar.component(.weekday, from: start)
        let leading = (firstWeekday - calendar.firstWeekday + 7) % 7

        var cells: [Date?] = Array(repeating: nil, count: leading)
        for dayNumber in dayRange {
            cells.append(calendar.date(byAdding: .day, value: dayNumber - 1, to: start))
        }
        let remainder = cells.count % 7
        if remainder != 0 {
            cells.append(contentsOf: Array(repeating: nil, count: 7 - remainder))
        }
        return cells
    }

    /// Single-letter weekday labels ordered by the calendar's first
    /// weekday (en_US: S M T W T F S; en_GB: M T W T F S S).
    static func weekdaySymbols(calendar: Calendar) -> [String] {
        let symbols = calendar.veryShortWeekdaySymbols
        let shift = calendar.firstWeekday - 1
        return Array(symbols[shift...] + symbols[..<shift])
    }

    /// The month `offset` months away from `month` (start-of-month).
    static func addMonths(_ offset: Int, to month: Date, calendar: Calendar) -> Date {
        let start = monthStart(containing: month, calendar: calendar)
        return calendar.date(byAdding: .month, value: offset, to: start) ?? start
    }

    /// "July 2026"-style title.
    static func title(for month: Date) -> String {
        month.formatted(.dateTime.month(.wide).year())
    }
}
