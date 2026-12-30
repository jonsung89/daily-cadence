import SwiftUI

/// Something the user wants to do regularly.
///
/// A goal counts once a day, however many notes match. Its week is the
/// calendar's own, starting on the day the iPhone's region starts it.
struct Goal: Identifiable, Hashable, Codable {
    static let maxNameLength = 60

    let id: UUID
    /// The ready-made goal it started from. `nil` when the user wrote it.
    var preset: String?
    var name: String
    var symbol: String
    var color: GoalColor
    /// How many days a week to aim for, when any day will do.
    var timesPerWeek: Int
    /// Set days, 1 = Sunday to 7 = Saturday. Empty means any days.
    var weekdays: Set<Int>
    /// What counts without being asked. Any note can also be added by hand.
    var counts: Set<GoalSource>
    /// Minutes after midnight.
    var reminderMinutes: Int?
    /// How to get there, for goals that have a plan.
    var plan: GoalPlan?
    var createdAt: Date
    var pausedAt: Date?
    var deletedAt: Date?

    init(
        id: UUID = UUID(), preset: String? = nil, name: String, symbol: String = "target",
        color: GoalColor = .sage, timesPerWeek: Int = 3, weekdays: Set<Int> = [],
        counts: Set<GoalSource> = [], reminderMinutes: Int? = nil, plan: GoalPlan? = nil, createdAt: Date = .now,
        pausedAt: Date? = nil, deletedAt: Date? = nil
    ) {
        self.id = id
        self.preset = preset
        self.name = name
        self.symbol = symbol
        self.color = color
        self.timesPerWeek = timesPerWeek
        self.weekdays = weekdays
        self.counts = counts
        self.reminderMinutes = reminderMinutes
        self.plan = plan
        self.createdAt = createdAt
        self.pausedAt = pausedAt
        self.deletedAt = deletedAt
    }

    var isPaused: Bool { pausedAt != nil }

    /// What one time is called, like "run" and "runs".
    var unit: GoalPreset.Unit { GoalPreset.find(preset)?.unit ?? GoalPreset.Unit(one: "day", many: "days") }

    /// What the plan's date is called on that day, like "Race day".
    func planned(on day: CalendarDay) -> String? {
        guard plan?.answers.until == day else { return nil }
        return PlanMaker.isRace(preset: preset, name: name) ? "Race day" : "The day you planned for"
    }

    /// The goal as it's saved: picked days only count while "Pick the days"
    /// is on.
    func onSetDays(_ usesSetDays: Bool) -> Goal {
        var goal = self
        if !usesSetDays { goal.weekdays = [] }
        return goal
    }

    /// Days a week to aim for.
    var target: Int { weekdays.isEmpty ? timesPerWeek : weekdays.count }

    /// Whether `day` is one of the days the user picked. Always `false` for a
    /// goal that can be done on any days.
    func isSet(for day: CalendarDay, calendar: Calendar = CalendarDay.gregorian) -> Bool {
        weekdays.contains(calendar.component(.weekday, from: day.date(calendar: calendar)))
    }

    /// "Every day", "At least 3 runs a week" or "Mon, Wed, Fri".
    func schedule(calendar: Calendar = .current) -> String {
        if target == 7 { return "Every day" }
        guard weekdays.isEmpty else {
            return Self.ordered(weekdays, calendar: calendar)
                .map { calendar.shortWeekdaySymbols[$0 - 1] }
                .joined(separator: ", ")
        }
        return "At least \(timesPerWeek) \(timesPerWeek == 1 ? unit.one : unit.many) a week"
    }

    /// Weekdays in the order this region's week has them.
    static func ordered(_ weekdays: some Sequence<Int>, calendar: Calendar = .current) -> [Int] {
        weekdays.sorted { ($0 - calendar.firstWeekday + 7) % 7 < ($1 - calendar.firstWeekday + 7) % 7 }
    }

    /// The seven days of the week `day` is in.
    static func week(of day: CalendarDay, calendar: Calendar = .current) -> [CalendarDay] {
        let date = day.date()
        let start = calendar.dateInterval(of: .weekOfYear, for: date)?.start ?? date
        let first = CalendarDay(start)
        return (0..<7).map { first.adding($0) }
    }
}

/// A day a goal was done.
struct GoalCompletion: Hashable, Codable {
    let goalId: UUID
    let day: CalendarDay
    /// The note that goes with it, if there is one.
    var noteId: UUID?
    /// The user checked it off, so it stays when the note is deleted.
    var byHand: Bool
}

/// The color of a goal's ring and marks. The names are what's stored.
enum GoalColor: String, Codable, CaseIterable, Identifiable {
    case clay, ochre, moss, sage, teal, dusk, plum, rose

    var id: String { rawValue }
    var title: String { rawValue.capitalized }

    var main: Color {
        switch self {
        case .clay:  .DS.workout
        case .ochre: .DS.meal
        case .moss:  .DS.activity
        case .sage:  .DS.sage
        case .teal:  .DS.appointment
        case .dusk:  .DS.sleep
        case .plum:  .DS.mood
        case .rose:  .DS.milestone
        }
    }

    var soft: Color {
        switch self {
        case .clay:  .DS.workoutSoft
        case .ochre: .DS.mealSoft
        case .moss:  .DS.activitySoft
        case .sage:  .DS.sageSoft
        case .teal:  .DS.appointmentSoft
        case .dusk:  .DS.sleepSoft
        case .plum:  .DS.moodSoft
        case .rose:  .DS.milestoneSoft
        }
    }
}
