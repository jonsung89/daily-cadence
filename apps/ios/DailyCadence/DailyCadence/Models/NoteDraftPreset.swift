import Foundation

/// A pre-configured starting point for the note editor.
///
/// Carries enough state to bootstrap a fresh `NoteDraftStore` into
/// "ready to be saved as X kind of note" without having to mutate the
/// shared draft singleton. Used by the FAB → Reminder flow to land
/// the user on the editor with `reminder` type + tomorrow 9:00 AM
/// + cascade offsets pre-applied — so the first thing they do is
/// type a title rather than configure four other fields.
///
/// Future entry points (Recurring template, Quick capture from a
/// notification action, etc.) can ship more presets without touching
/// the editor's core init shape — just add another static.
struct NoteDraftPreset: Hashable {
    let noteType: NoteType

    /// Pre-selected schedule. `nil` = leave the draft's `occurredAt`
    /// unset so the editor's default applies ("the day the user is
    /// viewing, at the current time-of-day") — right for journal-style
    /// presets like Workout; wrong for future-scheduled ones like
    /// Reminder, which set an explicit date.
    let occurredAt: Date?

    /// Pre-filled title, or `nil` to start blank. Seeding a title makes
    /// Save enabled immediately — right for presets where the type
    /// carries most of the meaning (a workout named "Morning workout"
    /// is fine to save as-is; a reminder titled "Reminder" is not).
    let titleSeed: String?

    /// Editor nav-bar title while this preset's session is open
    /// ("New reminder" / "New workout").
    let navTitle: String

    let details: NoteDetails?
    let tags: [String]?
    /// The goal this note is for.
    let goalId: UUID?
    let repeatRule: RepeatRule?
    /// The layout and look to start with.
    let look: Look?

    struct Look: Hashable {
        var body: [TextBlock]
        var background: MockNote.Background?
        var titleStyle: TextStyle?
        var prompts: NoteDraftStore.Prompts?
    }

    init(
        noteType: NoteType, occurredAt: Date?, titleSeed: String?, navTitle: String,
        details: NoteDetails? = nil, tags: [String]? = nil,
        goalId: UUID? = nil, repeatRule: RepeatRule? = nil, look: Look? = nil
    ) {
        self.noteType = noteType
        self.occurredAt = occurredAt
        self.titleSeed = titleSeed
        self.navTitle = navTitle
        self.details = details
        self.tags = tags
        self.goalId = goalId
        self.repeatRule = repeatRule
        self.look = look
    }

    /// Writing about a goal: a note of the kind that suits it.
    /// `day` is the one it was done on, when that may not be the one on
    /// screen.
    static func about(_ goal: Goal, on day: Date? = nil, viewing: Date? = nil) -> NoteDraftPreset {
        let isElsewhere = day.map { day in viewing.map { !Calendar.current.isDate($0, inSameDayAs: day) } ?? true } ?? false
        let log = log(goal.noteType)
        return NoteDraftPreset(
            noteType: log.noteType, occurredAt: isElsewhere ? day.map { NoteEditorScreen.combine(day: $0, timeOfDay: .now) } : nil,
            titleSeed: log.titleSeed, navTitle: goal.name,
            details: log.details, goalId: goal.id
        )
    }

    static func log(_ type: NoteType) -> NoteDraftPreset {
        log(type, now: .now, calendar: .current)
    }

    static func log(_ type: NoteType, now: Date, calendar: Calendar = .current) -> NoteDraftPreset {
        switch type {
        case .workout:
            return workout(now: now, calendar: calendar)
        case .reminder:
            return reminder
        case .appointment:
            return NoteDraftPreset(noteType: type, occurredAt: reminder.occurredAt, titleSeed: nil, navTitle: "New appointment")
        case .meal:
            let meal: NoteDetails.Meal
            switch calendar.component(.hour, from: now) {
            case ..<11: meal = .breakfast
            case 11..<15: meal = .lunch
            case 17..<22: meal = .dinner
            default: meal = .snack
            }
            return NoteDraftPreset(
                noteType: .meal, occurredAt: nil, titleSeed: nil, navTitle: "Log meal",
                details: NoteDetails(meal: meal)
            )
        case .general, .media:
            return NoteDraftPreset(noteType: type, occurredAt: nil, titleSeed: nil, navTitle: "New note")
        default:
            return NoteDraftPreset(
                noteType: type, occurredAt: nil, titleSeed: nil, navTitle: "Log \(type.isCustom ? type.title : type.title.lowercased())"
            )
        }
    }

    static func again(_ note: MockNote) -> NoteDraftPreset {
        NoteDraftPreset(
            noteType: note.type, occurredAt: nil, titleSeed: note.timelineTitle, navTitle: log(note.type).navTitle,
            details: note.details?.resetForRepeat.cleaned, tags: note.tags,
            look: note.textBodyBlocks.checklist.map { Look(body: [.paragraph($0)]) }
        )
    }

    /// FAB → Reminder preset. Reminder type, scheduled for
    /// **tomorrow at 9:00 AM** in the user's local calendar.
    /// `ReminderOffsetCascade` will fill `notificationOffsets`
    /// when this preset is applied to a draft store; the cascade
    /// for "1 day away" is `[1 day before, 1 hour before]`.
    ///
    /// Tomorrow 9 AM is the common-case sweet spot — far enough out
    /// that "1 day before" still has time to fire, recognizable as
    /// "the start of an ordinary day," and easy for the user to nudge
    /// forward via the date picker if their actual event is later.
    static var reminder: NoteDraftPreset {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: .now) ?? .now
        let tomorrowAtNine = cal.date(
            bySettingHour: 9,
            minute: 0,
            second: 0,
            of: tomorrow
        ) ?? tomorrow
        return NoteDraftPreset(
            noteType: .reminder,
            occurredAt: tomorrowAtNine,
            titleSeed: nil,
            navTitle: "New reminder"
        )
    }

    /// FAB → Workout preset (Beyond-MVP block). Workout type, title
    /// seeded by time-of-day ("Morning workout" — the Hevy/Strong
    /// convention), no explicit schedule (editor defaults to the viewed
    /// day at the current time, so logging yesterday's session from
    /// yesterday's timeline lands on yesterday). The editor's workout
    /// section is visible because of the type; the user's first act is
    /// "Add exercise."
    static func workout(now: Date = .now, calendar: Calendar = .current) -> NoteDraftPreset {
        let hour = calendar.component(.hour, from: now)
        let daypart: String
        switch hour {
        case 4..<12:  daypart = "Morning"
        case 12..<17: daypart = "Afternoon"
        case 17..<21: daypart = "Evening"
        default:      daypart = "Night"
        }
        return NoteDraftPreset(
            noteType: .workout,
            occurredAt: nil,
            titleSeed: "\(daypart) workout",
            navTitle: "New workout"
        )
    }

    /// Whether a workout still has the title it was given, not one the user
    /// chose.
    static func isWorkoutTitleSeed(_ title: String) -> Bool {
        ["", "Morning workout", "Afternoon workout", "Evening workout", "Night workout"]
            .contains(title.trimmingCharacters(in: .whitespacesAndNewlines))
    }
}
