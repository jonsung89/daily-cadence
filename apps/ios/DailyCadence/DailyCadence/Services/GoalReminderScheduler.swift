import Foundation
import OSLog
import UserNotifications

/// Reminders for goals, as notifications scheduled on this iPhone.
///
/// They're set for the next two weeks and set again whenever something
/// changes or the app opens. That way a day that's already done, or a week
/// that has reached its number, stays quiet, which a repeating notification
/// couldn't do.
final class GoalReminderScheduler {
    static let shared = GoalReminderScheduler()

    static let identifierPrefix = "goal."
    static let daysAhead = 14
    /// iOS keeps 64 at most for the whole app. Note reminders use up to
    /// `LocalReminderScheduler.pendingCap`.
    static let cap = 28

    struct Planned: Equatable {
        let goalId: UUID
        let date: Date
    }

    private let center: UNUserNotificationCenter
    private var refresh: Task<Void, Never>?
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "GoalReminderScheduler")

    init(center: UNUserNotificationCenter = .current()) { self.center = center }

    /// Changes come in bursts, so this waits a moment. A newer call replaces
    /// an older one.
    func refreshSoon() {
        refresh?.cancel()
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            await refreshNow()
        }
    }

    private func refreshNow() async {
        let status = await center.notificationSettings().authorizationStatus
        guard [.authorized, .provisional, .ephemeral].contains(status), !Task.isCancelled else { return }
        let old = await center.pendingNotificationRequests().map(\.identifier)
            .filter { $0.hasPrefix(Self.identifierPrefix) }
        guard !Task.isCancelled else { return }

        let store = GoalStore.shared
        let requests = Self.plan(store.goals, now: .now) { store.isDone($0, on: $1) }
            .compactMap { planned in store.goal(planned.goalId).map { Self.request(for: $0, at: planned.date) } }
        let wanted = Set(requests.map(\.identifier))
        center.removePendingNotificationRequests(withIdentifiers: old.filter { !wanted.contains($0) })
        await ChallengeReminderScheduler.makeRoom(for: requests)
        for request in requests {
            guard !Task.isCancelled else { return }
            do {
                try await center.add(request)
            } catch {
                log.error("Couldn't schedule a goal reminder: \(error.localizedDescription)")
            }
        }
    }

    /// When to remind, soonest first.
    ///
    /// A goal with set days is reminded on those. One for any days gets as
    /// many as it aims for, spread over the week. Neither is reminded on a
    /// day it's done, or once the week has what it needs.
    static func plan(
        _ goals: [Goal], now: Date, calendar: Calendar = .current,
        isDone: (UUID, CalendarDay) -> Bool
    ) -> [Planned] {
        let today = CalendarDay(now)
        var result: [Planned] = []
        for goal in goals where !goal.isPaused {
            guard let minutes = goal.reminderMinutes else { continue }
            // One that's waiting gets its first two weeks now, in case the app
            // isn't opened again before then.
            let from = max(today, goal.startsOn ?? today), end = from.adding(daysAhead)
            var week = Goal.week(of: from, calendar: calendar)
            while let first = week.first, first < end {
                let done = week.count { isDone(goal.id, $0) }
                guard done < goal.target else {
                    week = week.map { $0.adding(7) }
                    continue
                }
                let days: [CalendarDay]
                if goal.weekdays.isEmpty {
                    let count = max(1, min(7, goal.timesPerWeek))
                    days = (0..<count).map { week[($0 * 2 + 1) * 7 / (count * 2)] }
                } else {
                    days = week.filter { goal.isSet(for: $0) }
                }
                let open = days.filter { $0 >= from && !isDone(goal.id, $0) }
                    .compactMap { fireDate(on: $0, minutes: minutes) }
                    .filter { $0 > now }
                    .prefix(goal.weekdays.isEmpty ? goal.timesPerWeek - done : 7)
                result += open.filter { CalendarDay($0) < end }.map { Planned(goalId: goal.id, date: $0) }
                week = week.map { $0.adding(7) }
            }
        }
        return Array(result.sorted { $0.date < $1.date }.prefix(cap))
    }

    private static func fireDate(on day: CalendarDay, minutes: Int) -> Date? {
        CalendarDay.gregorian.date(bySettingHour: minutes / 60, minute: minutes % 60, second: 0, of: day.date())
    }

    static func request(for goal: Goal, at date: Date) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        content.title = goal.name
        content.body = GoalPreset.find(goal.preset)?.nudge ?? "A little bit counts."
        content.sound = .default
        content.userInfo = ["goalId": goal.id.uuidString.lowercased()]
        content.threadIdentifier = identifierPrefix + goal.id.uuidString.lowercased()
        let time = CalendarDay.gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: date)
        return UNNotificationRequest(
            identifier: "\(identifierPrefix)\(goal.id.uuidString.lowercased()).\(CalendarDay(date).string)",
            content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: false)
        )
    }

    /// For sign-out: the names belong to the person who just left.
    func cancelAll() async {
        refresh?.cancel()
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.hasPrefix(Self.identifierPrefix) })
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.hasPrefix(Self.identifierPrefix) })
    }
}
