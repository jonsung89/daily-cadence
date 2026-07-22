import Foundation
import Observation
import OSLog

/// UI-facing cache over `HealthDataSource` — the Progress dashboard
/// reads this. Holds the last 7 days of metrics + the week's workouts,
/// refreshed on dashboard appearance and app foregrounding.
///
/// Health data is device-local (HealthKit reads are free and fast), so
/// unlike the Supabase-backed stores there's no user-change reset —
/// signing out doesn't change whose phone this is.
@Observable
@MainActor
final class HealthStore {
    static let shared = HealthStore()

    private(set) var connection: HealthConnectionState? = nil
    /// Last 7 local-calendar days, oldest first (today last).
    private(set) var week: [HealthDayMetrics] = []
    /// This week's workout sessions, newest first.
    private(set) var weekWorkouts: [HealthWorkout] = []
    private(set) var isLoading = false
    private(set) var lastError: String?
    private(set) var lastRefreshed: Date? = nil

    private let source: HealthDataSource
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "HealthStore")

    /// Optional-with-fallback instead of a constructed default argument —
    /// default-arg thunks evaluate nonisolated and trip the Swift 6
    /// isolation checks; the (MainActor) init body resolves cleanly.
    init(source: HealthDataSource? = nil) {
        self.source = source ?? HealthKitDataSource()
    }

    var today: HealthDayMetrics? {
        week.last(where: { Calendar.current.isDateInToday($0.day) })
    }

    /// Workouts whose start falls on the current local day.
    var todayWorkouts: [HealthWorkout] {
        weekWorkouts.filter { Calendar.current.isDateInToday($0.start) }
    }

    /// 7-day averages for the summary cards.
    var averageSleepHours: Double? { HealthMath.average(week.map(\.sleepHours)) }
    var averageSteps: Double? { HealthMath.average(week.map { $0.steps.map(Double.init) }) }
    var averageRestingHeartRate: Double? { HealthMath.average(week.map(\.restingHeartRate)) }

    /// Re-evaluates availability + permission-request status. Cheap;
    /// call on every dashboard appearance.
    func refreshConnection() async {
        connection = await source.connectionState()
    }

    /// Presents the Health permission sheet, then pulls data.
    func connect() async {
        do {
            try await source.requestAuthorization()
        } catch {
            lastError = error.localizedDescription
            log.error("Health authorization failed: \(error.localizedDescription)")
        }
        await refreshConnection()
        await refresh()
    }

    /// Pulls the last 7 days of metrics + workouts. No-op unless
    /// `connection == .connected`.
    func refresh() async {
        guard connection == .connected else { return }
        if isLoading { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let cal = Calendar.current
            let now = Date.now
            async let metricsTask = source.metrics(days: 7, endingOn: now)
            async let workoutsTask = source.workouts(
                from: cal.date(byAdding: .day, value: -6, to: cal.startOfDay(for: now)) ?? now,
                to: now
            )
            week = try await metricsTask
            weekWorkouts = try await workoutsTask
            lastRefreshed = now
            lastError = nil
            log.info("Health refresh: \(self.week.count) days, \(self.weekWorkouts.count) workouts")
            // Auto-import new sessions as journal cards (dedupe by HK
            // uuid; removed imports never return). Runs after the data
            // lands so the dashboard never waits on inserts.
            if let userId = AuthStore.shared.currentUserId {
                await HealthAutoImporter.importNew(userId: userId, workouts: weekWorkouts)
            }
        } catch {
            lastError = error.localizedDescription
            log.error("Health refresh failed: \(error.localizedDescription)")
        }
    }
}
