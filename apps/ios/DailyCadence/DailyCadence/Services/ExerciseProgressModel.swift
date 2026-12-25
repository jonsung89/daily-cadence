import Foundation

/// Pure aggregation logic behind `ExerciseProgressScreen` (wireframe
/// Screen 5). Turns the flat `WorkoutSetSample` rows from the
/// `workout_sets` view into chartable per-day points + summary stats.
/// No I/O, no clock reads — everything takes explicit inputs so tests
/// pin behavior without a network or a wall clock.
enum ExerciseProgressModel {

    /// What the y-axis plots.
    enum Metric: String, CaseIterable, Identifiable {
        /// Heaviest set of the day (kg).
        case topSet
        /// Best Epley estimate of the day (kg).
        case estOneRepMax
        /// Total distance across the day's sets (meters) — used when
        /// the history is cardio-shaped.
        case distance
        /// Total time across the day's sets (seconds): planks, stretching,
        /// cardio logged without a distance.
        case duration
        /// Most reps in one set, for bodyweight exercises.
        case mostReps

        var id: String { rawValue }

        var title: String {
            switch self {
            case .topSet:       return "Top set"
            case .estOneRepMax: return "Est. 1RM"
            case .distance:     return "Distance"
            case .duration:     return "Time"
            case .mostReps:     return "Most reps"
            }
        }

        /// A `DayPoint` value in the unit the user reads it in.
        func displayValue(_ value: Double, weightUnit: WeightUnit, usesMiles: Bool) -> Double {
            switch self {
            case .topSet, .estOneRepMax: return weightUnit.displayValue(fromKg: value)
            case .distance:              return usesMiles ? value / 1609.344 : value / 1000
            case .duration:              return value / 60
            case .mostReps:              return value
            }
        }
    }

    /// What can be charted for this history, best first. Weighted lifts get
    /// the strength metrics; anything else, whatever was logged.
    static func availableMetrics(_ samples: [WorkoutSetSample]) -> [Metric] {
        if samples.contains(where: { $0.weightKg != nil }) { return [.topSet, .estOneRepMax] }
        var metrics: [Metric] = []
        if samples.contains(where: { ($0.distanceMeters ?? 0) > 0 }) { metrics.append(.distance) }
        if samples.contains(where: { ($0.durationSeconds ?? 0) > 0 }) { metrics.append(.duration) }
        if samples.contains(where: { ($0.reps ?? 0) > 0 }) { metrics.append(.mostReps) }
        return metrics
    }

    /// Chart time window.
    enum Range: String, CaseIterable, Identifiable {
        case oneMonth = "1M"
        case threeMonths = "3M"
        case sixMonths = "6M"
        case all = "All"

        var id: String { rawValue }

        var months: Int? {
            switch self {
            case .oneMonth:    return 1
            case .threeMonths: return 3
            case .sixMonths:   return 6
            case .all:         return nil
            }
        }
    }

    struct DayPoint: Hashable, Identifiable {
        var id: Date { day }
        let day: Date
        /// Metric value in canonical units (kg for weight metrics,
        /// meters for distance). Display conversion is the view's job.
        let value: Double
        /// Reps of the top set that produced `value` (weight metrics
        /// only) — surfaced in the selection tooltip.
        let reps: Int?
    }

    struct Stats: Hashable {
        let heaviestKg: Double?
        let heaviestReps: Int?
        let heaviestDay: Date?
        let bestEstOneRepMaxKg: Double?
        let lastDay: Date?
        let lastTopSetKg: Double?
        let lastTopSetReps: Int?
        let daysLogged: Int
    }

    /// Filters samples to the window ending at `now`.
    static func filter(
        _ samples: [WorkoutSetSample],
        range: Range,
        now: Date = .now,
        calendar: Calendar = .current
    ) -> [WorkoutSetSample] {
        guard let months = range.months,
              let cutoff = calendar.date(byAdding: .month, value: -months, to: now)
        else { return samples }
        return samples.filter { $0.occurredAt >= cutoff }
    }

    /// Collapses set rows into one point per local-calendar day.
    static func dayPoints(
        _ samples: [WorkoutSetSample],
        metric: Metric,
        calendar: Calendar = .current
    ) -> [DayPoint] {
        let byDay = Dictionary(grouping: samples) {
            calendar.startOfDay(for: $0.occurredAt)
        }
        var points: [DayPoint] = []
        for (day, rows) in byDay {
            switch metric {
            case .topSet:
                guard let top = rows
                    .filter({ $0.weightKg != nil })
                    .max(by: { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) })
                else { continue }
                points.append(DayPoint(day: day, value: top.weightKg ?? 0, reps: top.reps))
            case .estOneRepMax:
                guard let best = rows
                    .compactMap({ row -> (Double, Int?)? in
                        guard let est = row.estimatedOneRepMaxKg else { return nil }
                        return (est, row.reps)
                    })
                    .max(by: { $0.0 < $1.0 })
                else { continue }
                points.append(DayPoint(day: day, value: best.0, reps: best.1))
            case .distance:
                let total = rows.reduce(0.0) { $0 + ($1.distanceMeters ?? 0) }
                guard total > 0 else { continue }
                points.append(DayPoint(day: day, value: total, reps: nil))
            case .duration:
                let total = rows.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                guard total > 0 else { continue }
                points.append(DayPoint(day: day, value: Double(total), reps: nil))
            case .mostReps:
                guard let most = rows.compactMap(\.reps).max(), most > 0 else { continue }
                points.append(DayPoint(day: day, value: Double(most), reps: most))
            }
        }
        return points.sorted { $0.day < $1.day }
    }

    /// Summary stats over the FULL history (not the filtered window —
    /// "Heaviest ever" should not shrink when the user taps 1M).
    static func stats(_ samples: [WorkoutSetSample], calendar: Calendar = .current) -> Stats {
        let weighted = samples.filter { $0.weightKg != nil }
        let heaviest = weighted.max { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) }
        let bestEst = samples.compactMap(\.estimatedOneRepMaxKg).max()

        let lastDay = samples.map(\.occurredAt).max().map { calendar.startOfDay(for: $0) }
        var lastTop: WorkoutSetSample? = nil
        if let lastDay {
            lastTop = samples
                .filter { calendar.startOfDay(for: $0.occurredAt) == lastDay && $0.weightKg != nil }
                .max { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) }
        }

        let days = Set(samples.map { calendar.startOfDay(for: $0.occurredAt) })

        return Stats(
            heaviestKg: heaviest?.weightKg,
            heaviestReps: heaviest?.reps,
            heaviestDay: heaviest.map { calendar.startOfDay(for: $0.occurredAt) },
            bestEstOneRepMaxKg: bestEst,
            lastDay: lastDay,
            lastTopSetKg: lastTop?.weightKg,
            lastTopSetReps: lastTop?.reps,
            daysLogged: days.count
        )
    }

    /// Rows for the "Recent" list: one per day, newest first, with the
    /// day's top set + set count.
    struct RecentRow: Hashable, Identifiable {
        var id: Date { day }
        let day: Date
        let topSetKg: Double?
        let topSetReps: Int?
        let setCount: Int
        let totalDistanceMeters: Double
        let totalDurationSeconds: Int
    }

    static func recentRows(
        _ samples: [WorkoutSetSample],
        limit: Int = 10,
        calendar: Calendar = .current
    ) -> [RecentRow] {
        let byDay = Dictionary(grouping: samples) {
            calendar.startOfDay(for: $0.occurredAt)
        }
        return byDay
            .map { day, rows -> RecentRow in
                let top = rows
                    .filter { $0.weightKg != nil }
                    .max { ($0.weightKg ?? 0) < ($1.weightKg ?? 0) }
                return RecentRow(
                    day: day,
                    topSetKg: top?.weightKg,
                    topSetReps: top?.reps,
                    setCount: rows.count,
                    totalDistanceMeters: rows.reduce(0) { $0 + ($1.distanceMeters ?? 0) },
                    totalDurationSeconds: rows.reduce(0) { $0 + ($1.durationSeconds ?? 0) }
                )
            }
            .sorted { $0.day > $1.day }
            .prefix(limit)
            .map { $0 }
    }
}
