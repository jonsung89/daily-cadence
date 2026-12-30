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
    /// The last year, for Progress. Read when that screen needs it.
    private(set) var year: [HealthDayMetrics] = []
    @ObservationIgnored private var yearReadAt = Date.distantPast
    /// This week's workout sessions, newest first.
    private(set) var weekWorkouts: [HealthWorkout] = []
    /// `weekWorkouts` with recordings of the same workout put together.
    var weekSessions: [HealthSession] { HealthMatcher.sessions(from: weekWorkouts) }
    /// Connected before the app could show heart rate, and not asked yet.
    private(set) var needsHeartRate = false
    private(set) var isLoading = false
    private(set) var lastError: String?

    @ObservationIgnored private var refreshAgain = false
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

    /// Re-evaluates availability + permission-request status. Cheap;
    /// call on every dashboard appearance.
    func refreshConnection() async {
        connection = await source.connectionState()
        needsHeartRate = connection == .connected ? await source.needsHeartRateRequest() : false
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

    /// For the app opening and a workout being saved: whatever a watch, ring
    /// or band has recorded finds its note without a visit to Progress.
    func syncInBackground() {
        guard !DevFlags.isUnitTesting else { return }
        Task {
            await refreshConnection()
            await refresh()
        }
    }

    /// Reads the last year of days, at most every few minutes unless asked.
    func loadYear(force: Bool = false) async {
        guard connection == .connected, force || yearReadAt < .now - 300 else { return }
        do {
            year = try await source.metrics(days: 366, endingOn: .now)
            yearReadAt = .now
        } catch {
            log.error("Reading the year failed: \(error.localizedDescription)")
        }
    }

    /// Pulls the last 7 days of metrics + workouts. No-op unless
    /// `connection == .connected`.
    func refresh() async {
        guard connection == .connected else { return }
        if isLoading {
            // What this call is for may have changed since that one started.
            refreshAgain = true
            return
        }
        isLoading = true
        defer {
            isLoading = false
            if refreshAgain {
                refreshAgain = false
                Task { await refresh() }
            }
        }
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
            lastError = nil
            log.info("Health refresh: \(self.week.count) days, \(self.weekWorkouts.count) workouts")
            // Adds the sessions to the workouts they belong to, and the rest
            // as cards. Runs after the data lands so the dashboard never
            // waits on it.
            if let userId = AuthStore.shared.currentUserId {
                await HealthAutoImporter.sync(userId: userId, workouts: weekWorkouts)
            }
        } catch {
            lastError = error.localizedDescription
            log.error("Health refresh failed: \(error.localizedDescription)")
        }
    }
}
