import Foundation
import Observation
import OSLog
import UserNotifications

/// One reminder per open day. Leave room for both other schedulers.
@Observable
final class ChallengeReminderScheduler {
    static let shared = ChallengeReminderScheduler()
    nonisolated static let cap = 64

    nonisolated static let identifierPrefix = "challenge."

    /// A reminder already scheduled and being refreshed needs only one slot.
    static func availableSlots(pending: [String], planned: [String]) -> Int {
        let others = Set(pending.filter { !$0.hasPrefix(identifierPrefix) }).union(planned)
        return max(0, cap - others.count)
    }

    /// The challenge reminders furthest away, when there isn't room for new goal
    /// or note reminders. Challenges use every free slot, and iOS drops the rest.
    nonisolated static func toMakeRoom(pending: [String], adding: [String]) -> [String] {
        let extra = Set(pending).union(adding).count - cap
        guard extra > 0 else { return [] }
        // The identifier ends with its date.
        return Array(pending.filter { $0.hasPrefix(identifierPrefix) }
            .sorted { ($0.suffix(10), $0) > ($1.suffix(10), $1) }.prefix(extra))
    }

    /// Goal and note reminders call this before they're added.
    static func makeRoom(for requests: [UNNotificationRequest]) async {
        let center = UNUserNotificationCenter.current()
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let removed = toMakeRoom(pending: pending, adding: requests.map(\.identifier))
        if !removed.isEmpty { center.removePendingNotificationRequests(withIdentifiers: removed) }
    }

    struct Planned: Equatable {
        let challengeId: UUID
        let date: Date
        let title: String
        let body: String
    }

    static func plan(_ challenges: [Challenge], now: Date, day: (UUID, CalendarDay) -> ChallengeDay) -> [Planned] {
        var result: [Planned] = []
        for challenge in challenges where challenge.deletedAt == nil && challenge.leftAt == nil {
            guard let minutes = challenge.reminderMinutes, (0..<1440).contains(minutes) else { continue }
            let today = challenge.day(at: now)
            let first = max(today, challenge.startsOn)
            var count = 0
            for offset in 0...GoalReminderScheduler.daysAhead {
                if count == GoalReminderScheduler.daysAhead { break }
                let date = first.adding(offset)
                guard date <= challenge.endsOn else { break }
                // A reminder at 1 AM on a day ending at 2 AM is on the next calendar date.
                let fireDay = minutes < challenge.dayEndsAt ? date.adding(1) : date
                guard let fire = CalendarDay.gregorian.date(bySettingHour: minutes / 60, minute: minutes % 60,
                                                            second: 0, of: fireDay.date()),
                      fire > now, challenge.day(at: fire) == date else { continue }
                let item = day(challenge.id, date)
                guard !item.isComplete(for: challenge) else { continue }
                let number = challenge.number(of: date)
                let left = challenge.tasks(on: date).count - item.doneCount(of: challenge)
                let body = date == today ? "\(left) left for day \(number)" : "Day \(number)"
                count += 1
                result.append(Planned(challengeId: challenge.id, date: fire, title: challenge.name, body: body))
            }
        }
        let soonest = result.sorted { ($0.date, $0.challengeId.uuidString) < ($1.date, $1.challengeId.uuidString) }
        return Array(soonest.prefix(cap))
    }

    static func request(for planned: Planned) -> UNNotificationRequest {
        let content = UNMutableNotificationContent()
        let id = planned.challengeId.uuidString.lowercased()
        content.title = planned.title
        content.body = planned.body
        content.sound = .default
        content.userInfo = ["challengeId": id]
        content.threadIdentifier = identifierPrefix + id
        let time = CalendarDay.gregorian.dateComponents([.year, .month, .day, .hour, .minute], from: planned.date)
        return UNNotificationRequest(
            identifier: "\(identifierPrefix)\(id).\(CalendarDay(planned.date).string)", content: content,
            trigger: UNCalendarNotificationTrigger(dateMatching: time, repeats: false)
        )
    }

    private let center = UNUserNotificationCenter.current()
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "ChallengeReminderScheduler")
    @ObservationIgnored private var refresh: Task<Void, Never>?
    private(set) var notificationsAreOff = false

    /// A refresh started by saving the challenge may finish before the permission prompt does.
    func requestPermissionAndRefresh() async {
        let allowed = await LocalReminderScheduler.shared.requestPermissionIfNeeded()
        notificationsAreOff = !allowed
        if allowed { refreshSoon() }
    }

    func refreshSoon() {
        refresh?.cancel()
        refresh = Task {
            try? await Task.sleep(for: .milliseconds(500))
            guard !Task.isCancelled else { return }
            let status = await center.notificationSettings().authorizationStatus
            guard !Task.isCancelled else { return }
            notificationsAreOff = status == .denied
            guard [.authorized, .provisional, .ephemeral].contains(status) else { return }
            let old = await center.pendingNotificationRequests().map(\.identifier)
            guard !Task.isCancelled else { return }
            let store = ChallengeStore.shared, goals = GoalStore.shared, now = Date.now
            let planned = GoalReminderScheduler.plan(goals.goals, now: now) { goals.isDone($0, on: $1) }
                .compactMap { fire in goals.goal(fire.goalId).map { GoalReminderScheduler.request(for: $0, at: fire.date) } }
            let notes = LocalReminderScheduler.computeRequests(from: TimelineStore.shared.unsentReminders,
                                                               cap: LocalReminderScheduler.pendingCap, now: now)
            let slots = Self.availableSlots(pending: old, planned: (planned + notes).map(\.identifier))
            let requests = Self.plan(store.challenges, now: now) { store.day($0, on: $1) }
                .prefix(slots).map { Self.request(for: $0) }
            let wanted = Set(requests.map(\.identifier))
            center.removePendingNotificationRequests(withIdentifiers: old.filter {
                $0.hasPrefix(Self.identifierPrefix) && !wanted.contains($0)
            })
            for request in requests {
                guard !Task.isCancelled else { return }
                if !old.contains(request.identifier) {
                    // A note refresh can finish while we're adding these.
                    let pending = await center.pendingNotificationRequests()
                    guard !Task.isCancelled else { return }
                    if pending.count >= Self.cap { continue }
                }
                do { try await center.add(request) }
                catch { log.error("Couldn't schedule a challenge reminder: \(error.localizedDescription)") }
            }
        }
    }

    func cancelAll() async {
        let previous = refresh
        previous?.cancel()
        await previous?.value
        let pending = await center.pendingNotificationRequests().map(\.identifier)
        let delivered = await center.deliveredNotifications().map(\.request.identifier)
        center.removePendingNotificationRequests(withIdentifiers: pending.filter { $0.hasPrefix(Self.identifierPrefix) })
        center.removeDeliveredNotifications(withIdentifiers: delivered.filter { $0.hasPrefix(Self.identifierPrefix) })
    }
}
