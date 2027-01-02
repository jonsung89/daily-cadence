import Foundation

/// The limits and start action used by challenge setup.
enum ChallengeJoinDraft {
    static let lengths = 1...365
    static let maxTasks = 12
    static let maxDetailLength = 120
    static let defaultReminderMinutes = 20 * 60

    static func readyMade(_ preset: ChallengePreset, level: ChallengePreset.Level, now: Date) -> Challenge {
        var draft = preset.challenge(level, startsOn: CalendarDay(now))
        draft.startsOn = draft.day(at: now)
        return draft
    }

    static func custom(now: Date) -> Challenge {
        var draft = Challenge(name: "", length: 30, tasks: [], startsOn: CalendarDay(now), dayEndsAt: 2 * 60)
        draft.startsOn = draft.day(at: now)
        return draft
    }

    static func trimmed(_ text: String, limit: Int) -> String {
        let result = text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(limit)
        return String(result).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func length(_ text: String) -> Int? {
        guard let n = Int(text.trimmingCharacters(in: .whitespacesAndNewlines)), lengths.contains(n) else { return nil }
        return n
    }

    static func latestStart(from today: CalendarDay) -> CalendarDay {
        let calendar = CalendarDay.gregorian
        return CalendarDay(calendar.date(byAdding: .year, value: 1, to: today.date()) ?? today.date())
    }

    static func nextMonday(after today: CalendarDay) -> CalendarDay {
        let weekday = CalendarDay.gregorian.component(.weekday, from: today.date())
        return today.adding((8 - weekday) % 7 + 1)
    }

    static func startTitle(for day: CalendarDay, today: CalendarDay) -> String {
        if day == today { return "Start today" }
        if day == nextMonday(after: today) { return "Start on Monday" }
        return "Start \(day.date().formatted(.dateTime.month(.wide).day()))"
    }

    /// An unset first day in a new draft follows the challenge's own clock.
    static func firstDay(for draft: Challenge, isNew: Bool, pickedStart: CalendarDay?, today: CalendarDay) -> CalendarDay {
        if !isNew, pickedStart == nil { return draft.startsOn }
        return min(max(pickedStart ?? today, today), latestStart(from: today))
    }

    enum Issue: LocalizedError, Equatable {
        case noTasks, tooManyTasks, noName, invalidLength, unnamedTask

        var errorDescription: String? {
            switch self {
            case .noTasks: "Add at least one task to start."
            case .tooManyTasks: "Keep up to 12 tasks. Remove one to make room."
            case .noName: "Give your challenge a name."
            case .invalidLength: "Choose a length from 1 to 365 days."
            case .unnamedTask: "Give each task a name."
            }
        }
    }

    /// Saves through the same store as the day page and opens that page from Goals.
    static func save(
        _ draft: Challenge, length: String, isNew: Bool, pickedStart: CalendarDay? = nil, now: Date,
        store: ChallengeStore, navigator: ChallengeNavigator, requestReminderPermission: () -> Void
    ) throws {
        var challenge = draft
        guard !challenge.tasks.isEmpty else { throw Issue.noTasks }
        guard challenge.tasks.count <= maxTasks else { throw Issue.tooManyTasks }
        challenge.name = trimmed(challenge.name, limit: Challenge.maxNameLength)
        guard !challenge.name.isEmpty else { throw Issue.noName }
        guard let duration = Self.length(length) else { throw Issue.invalidLength }
        challenge.length = duration
        challenge.startsOn = firstDay(for: draft, isNew: isNew, pickedStart: pickedStart, today: draft.day(at: now))
        challenge.tasks = challenge.tasks.map { task in
            var task = task
            task.name = trimmed(task.name, limit: ChallengeTask.maxNameLength)
            let detail = trimmed(task.detail ?? "", limit: maxDetailLength)
            task.detail = detail.isEmpty ? nil : detail
            return task
        }
        guard challenge.tasks.allSatisfy({ !$0.name.isEmpty }) else { throw Issue.unnamedTask }
        store.save(challenge)
        navigator.replaceAll(.day(challenge.id))
        if isNew, challenge.reminderMinutes != nil { requestReminderPermission() }
    }
}
