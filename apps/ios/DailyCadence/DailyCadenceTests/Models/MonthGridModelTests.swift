import Foundation
import Testing
@testable import DailyCadence

/// Month-grid math for the Calendar tab. Uses hand-built calendars
/// (fixed firstWeekday) so results don't depend on the test host's
/// locale settings.
struct MonthGridModelTests {

    /// Gregorian calendar pinned to a first weekday.
    private func calendar(firstWeekday: Int) -> Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = firstWeekday
        cal.timeZone = TimeZone(identifier: "America/Chicago")!
        return cal
    }

    private func date(_ y: Int, _ m: Int, _ d: Int, _ cal: Calendar) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d))!
    }

    @Test func monthStartNormalizes() {
        let cal = calendar(firstWeekday: 1)
        let mid = date(2026, 7, 22, cal)
        let start = MonthGridModel.monthStart(containing: mid, calendar: cal)
        let comps = cal.dateComponents([.year, .month, .day, .hour], from: start)
        #expect(comps.year == 2026)
        #expect(comps.month == 7)
        #expect(comps.day == 1)
        #expect(comps.hour == 0)
    }

    @Test func july2026SundayFirstLayout() {
        // July 1, 2026 is a Wednesday. Sunday-first grid → 3 leading
        // blanks, 31 days, padded to 35 cells.
        let cal = calendar(firstWeekday: 1)
        let cells = MonthGridModel.cells(forMonthContaining: date(2026, 7, 15, cal), calendar: cal)
        #expect(cells.count == 35)
        #expect(cells.prefix(3).allSatisfy { $0 == nil })
        #expect(cells[3].map { cal.component(.day, from: $0) } == 1)
        #expect(cells[33].map { cal.component(.day, from: $0) } == 31)
        #expect(cells[34] == nil)
    }

    @Test func mondayFirstShiftsLeading() {
        // Monday-first: July 1, 2026 (Wed) sits after 2 blanks.
        let cal = calendar(firstWeekday: 2)
        let cells = MonthGridModel.cells(forMonthContaining: date(2026, 7, 15, cal), calendar: cal)
        #expect(cells.prefix(2).allSatisfy { $0 == nil })
        #expect(cells[2].map { cal.component(.day, from: $0) } == 1)
    }

    @Test func exactWeeksMonthHasNoPadding() {
        // Feb 2026: Feb 1 is a Sunday, 28 days → exactly 4 rows in a
        // Sunday-first grid, zero blanks either side.
        let cal = calendar(firstWeekday: 1)
        let cells = MonthGridModel.cells(forMonthContaining: date(2026, 2, 10, cal), calendar: cal)
        #expect(cells.count == 28)
        #expect(cells.allSatisfy { $0 != nil })
    }

    @Test func cellCountAlwaysMultipleOfSeven() {
        let cal = calendar(firstWeekday: 1)
        for month in 1...12 {
            let cells = MonthGridModel.cells(forMonthContaining: date(2026, month, 5, cal), calendar: cal)
            #expect(cells.count % 7 == 0, "month \(month)")
        }
    }

    @Test func weekdaySymbolsRotateWithFirstWeekday() {
        let sundayFirst = MonthGridModel.weekdaySymbols(calendar: calendar(firstWeekday: 1))
        let mondayFirst = MonthGridModel.weekdaySymbols(calendar: calendar(firstWeekday: 2))
        #expect(sundayFirst.count == 7)
        #expect(mondayFirst.first == sundayFirst[1])
        #expect(mondayFirst.last == sundayFirst[0])
    }

    @Test func addMonthsCrossesYearBoundary() {
        let cal = calendar(firstWeekday: 1)
        let dec = MonthGridModel.monthStart(containing: date(2026, 12, 15, cal), calendar: cal)
        let jan = MonthGridModel.addMonths(1, to: dec, calendar: cal)
        let comps = cal.dateComponents([.year, .month], from: jan)
        #expect(comps.year == 2027)
        #expect(comps.month == 1)

        let nov = MonthGridModel.addMonths(-1, to: dec, calendar: cal)
        #expect(cal.component(.month, from: nov) == 11)
    }
}
