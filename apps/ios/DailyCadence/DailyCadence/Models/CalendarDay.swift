import Foundation

/// A day on the calendar, without a time or time zone. Goals are done on a
/// day, and that day must stay the same after a flight.
struct CalendarDay: Hashable, Codable, Comparable {
    let year: Int
    let month: Int
    let day: Int

    /// The server's `date` columns are Gregorian, whichever calendar the
    /// iPhone is set to.
    static let gregorian: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }()

    init(_ date: Date, calendar: Calendar = gregorian) {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        year = parts.year ?? 1
        month = parts.month ?? 1
        day = parts.day ?? 1
    }

    init?(_ string: String) {
        let parts = string.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        (year, month, day) = (parts[0], parts[1], parts[2])
    }

    static var today: CalendarDay { CalendarDay(.now) }

    var string: String { String(format: "%04d-%02d-%02d", year, month, day) }

    /// The first of this day's month, which stands for the month.
    var monthStart: CalendarDay { CalendarDay(year: year, month: month, day: 1) }

    private init(year: Int, month: Int, day: Int) {
        (self.year, self.month, self.day) = (year, month, day)
    }

    /// When the day begins here.
    func date(calendar: Calendar = gregorian) -> Date {
        let noon = calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? .now
        return calendar.startOfDay(for: noon)
    }

    func adding(_ days: Int, calendar: Calendar = gregorian) -> CalendarDay {
        CalendarDay(calendar.date(byAdding: .day, value: days, to: date(calendar: calendar)) ?? .now, calendar: calendar)
    }

    static func < (a: CalendarDay, b: CalendarDay) -> Bool {
        (a.year, a.month, a.day) < (b.year, b.month, b.day)
    }
}
