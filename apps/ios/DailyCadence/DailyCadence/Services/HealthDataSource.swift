import Foundation
import HealthKit

/// Apple Health integration (Beyond-MVP block).
///
/// **Why HealthKit first, not vendor APIs:** WHOOP, Oura, and Apple
/// Watch all sync their sleep / workouts / heart data into Apple
/// Health. Reading Health gets all of them through one native,
/// no-OAuth, on-device API. Direct vendor integrations (WHOOP recovery
/// %, Oura readiness score — fields that never reach Health) are a
/// Phase 2 item tracked in PROGRESS 🧭 Next.
///
/// `HealthDataSource` is the seam (same pattern as `MediaStorage`):
/// `HealthKitDataSource` is the real implementation; tests mock the
/// protocol; `HealthMath` holds the pure aggregation logic that unit
/// tests pin directly.

// MARK: - Models

/// One local-calendar day of Health metrics. `nil` = no data for that
/// field (source not worn / permission denied for that type — HealthKit
/// deliberately doesn't distinguish these for reads).
struct HealthDayMetrics: Hashable {
    let day: Date
    var steps: Int?
    var activeEnergyKcal: Double?
    var exerciseMinutes: Int?
    var restingHeartRate: Double?
    var hrvMs: Double?
    var sleepHours: Double?
    /// The night that ended this morning, without naps.
    var night: HealthNight?
}

struct HealthNight: Hashable {
    /// Time asleep, without the time awake in bed.
    let minutes: Int
    let wokeUp: Date
}

/// One logged workout session from Health (Watch, WHOOP, Oura, manual).
struct HealthWorkout: Hashable, Identifiable {
    let id: UUID
    let activityName: String
    let systemImage: String
    let start: Date
    let end: Date
    let energyKcal: Double?
    let distanceMeters: Double?
    /// Human-readable source ("Apple Watch", "WHOOP").
    let sourceName: String
    var isFromWatch = false
    var averageHeartRate: Double? = nil
    var maxHeartRate: Double? = nil
    /// Averages of equal stretches of the workout, start to end.
    var heartRates: [Int]? = nil

    var durationMinutes: Int {
        Int((end.timeIntervalSince(start) / 60).rounded())
    }
}

enum HealthConnectionState: Equatable {
    /// Health data isn't available on this device (iPad without Health).
    case unavailable
    /// We haven't shown the permission sheet yet — surface a Connect card.
    case needsRequest
    /// The permission sheet has been presented (grant status for reads
    /// is invisible by HealthKit design — absent data and denied reads
    /// look identical).
    case connected
}

// MARK: - Protocol

protocol HealthDataSource {
    var isHealthDataAvailable: Bool { get }
    func connectionState() async -> HealthConnectionState
    func requestAuthorization() async throws
    /// Heart rate was added later, so people who connected before haven't
    /// been asked for it. The rest works without it.
    func needsHeartRateRequest() async -> Bool
    /// Per-day metrics for the `days` local-calendar days ending on (and
    /// including) `endingOn`. Oldest first; every day present.
    func metrics(days: Int, endingOn: Date) async throws -> [HealthDayMetrics]
    func workouts(from start: Date, to end: Date) async throws -> [HealthWorkout]
}

// MARK: - Pure aggregation helpers (unit-tested)

enum HealthMath {

    /// Minimal sleep-sample shape so tests don't need HKCategorySample.
    struct SleepSample: Hashable {
        let start: Date
        let end: Date
        /// Bundle id (or any stable id) of the writing app/device.
        let sourceId: String
        /// True for asleep-stage values (core/deep/REM/unspecified) —
        /// inBed/awake samples must be filtered out by the caller.
        let isAsleep: Bool
    }

    /// Total asleep hours per wake-day. A night belongs to the morning it
    /// ends on. A watch writes a night as many short samples, so one that
    /// ends before midnight still has to count toward the next day: anything
    /// ending after 6 PM does.
    ///
    /// **Multi-source rule: max-per-source, not sum.** iPhone, Watch,
    /// WHOOP, and Oura can all write the same night; summing would
    /// double- or triple-count it. Per day, each source's samples sum
    /// to that source's total, and the day reports the LARGEST source
    /// total — "the most complete picture of the night, counted once."
    static func sleepHoursByDay(
        _ samples: [SleepSample],
        calendar: Calendar = .current
    ) -> [Date: Double] {
        var bySourceByDay: [Date: [String: TimeInterval]] = [:]
        // How far each source has been counted, in case its samples overlap.
        var counted: [String: Date] = [:]
        for sample in samples.sorted(by: { $0.start < $1.start }) where sample.isAsleep {
            let day = calendar.startOfDay(for: sample.end.addingTimeInterval(6 * 3600))
            let duration = sample.end.timeIntervalSince(max(sample.start, counted[sample.sourceId] ?? .distantPast))
            guard duration > 0 else { continue }
            counted[sample.sourceId] = sample.end
            bySourceByDay[day, default: [:]][sample.sourceId, default: 0] += duration
        }
        return bySourceByDay.mapValues { perSource in
            (perSource.values.max() ?? 0) / 3600.0
        }
    }

    /// The longest sleep of each wake-day, from the source that recorded the
    /// most of it. Short gaps are time awake; a long one ends the night.
    static func nights(_ samples: [SleepSample], calendar: Calendar = .current) -> [Date: HealthNight] {
        var best: [Date: HealthNight] = [:]
        for (_, samples) in Dictionary(grouping: samples.filter { $0.isAsleep && $0.end > $0.start }, by: \.sourceId) {
            var blocks: [(asleep: TimeInterval, end: Date)] = []
            for sample in samples.sorted(by: { $0.start < $1.start }) {
                let length = sample.end.timeIntervalSince(sample.start)
                if let last = blocks.last, sample.start.timeIntervalSince(last.end) < 90 * 60 {
                    // Only the part not covered yet, in case samples overlap.
                    let added = min(length, max(0, sample.end.timeIntervalSince(last.end)))
                    blocks[blocks.count - 1] = (last.asleep + added, max(last.end, sample.end))
                } else {
                    blocks.append((length, sample.end))
                }
            }
            for block in blocks {
                let day = calendar.startOfDay(for: block.end.addingTimeInterval(6 * 3600))
                let minutes = Int((block.asleep / 60).rounded())
                if minutes > (best[day]?.minutes ?? 0) { best[day] = HealthNight(minutes: minutes, wokeUp: block.end) }
            }
        }
        return best
    }

    /// Display name + SF Symbol for a workout activity type raw value.
    /// Kept as a rawValue switch so the pure helper doesn't need
    /// HealthKit linked in unit tests.
    static func activityPresentation(rawValue: UInt) -> (name: String, systemImage: String) {
        switch HKWorkoutActivityType(rawValue: rawValue) {
        case .running:                      return ("Run", "figure.run")
        case .walking:                      return ("Walk", "figure.walk")
        case .cycling:                      return ("Cycle", "figure.outdoor.cycle")
        case .hiking:                       return ("Hike", "figure.hiking")
        case .swimming:                     return ("Swim", "figure.pool.swim")
        case .traditionalStrengthTraining:  return ("Strength", "dumbbell")
        case .functionalStrengthTraining:   return ("Functional", "figure.strengthtraining.functional")
        case .highIntensityIntervalTraining: return ("HIIT", "figure.highintensity.intervaltraining")
        case .yoga:                         return ("Yoga", "figure.yoga")
        case .pilates:                      return ("Pilates", "figure.pilates")
        case .coreTraining:                 return ("Core", "figure.core.training")
        case .elliptical:                   return ("Elliptical", "figure.elliptical")
        case .rowing:                       return ("Row", "figure.rower")
        case .stairClimbing:                return ("Stairs", "figure.stairs")
        case .dance, .cardioDance:          return ("Dance", "figure.dance")
        case .boxing, .kickboxing:          return ("Boxing", "figure.boxing")
        case .martialArts:                  return ("Martial arts", "figure.martial.arts")
        case .tennis:                       return ("Tennis", "figure.tennis")
        case .basketball:                   return ("Basketball", "figure.basketball")
        case .soccer:                       return ("Soccer", "figure.indoor.soccer")
        case .golf:                         return ("Golf", "figure.golf")
        case .climbing:                     return ("Climb", "figure.climbing")
        case .jumpRope:                     return ("Jump rope", "figure.jumprope")
        case .crossTraining:                return ("Cross-train", "figure.cross.training")
        case .mindAndBody:                  return ("Mind & body", "figure.mind.and.body")
        case .cooldown, .flexibility:       return ("Stretch", "figure.flexibility")
        default:                            return ("Workout", "figure.mixed.cardio")
        }
    }
}

// MARK: - Dev seeding (simulator verification)

#if DEBUG
/// Writes one deterministic week of synthetic Health samples into the
/// simulator's (empty) Health store, so the dashboard's read pipeline can
/// be verified with data without a physical phone. Triggered by
/// `-devSeedHealthData`; compiled out of Release entirely — production
/// builds never request Health write access.
///
/// Not seedable: `appleExerciseTime` (Apple-private, read-only), so the
/// exercise-minutes figure stays "—" on the simulator.
enum HealthDevSeeder {
    private static let seededDefaultsKey = "DailyCadence.dev.healthSeeded.months"

    private static var isSeeding = false

    static func seedIfNeeded() async {
        guard DevFlags.seedHealthData, !isSeeding,
              HKHealthStore.isHealthDataAvailable()
        else { return }

        isSeeding = true
        defer { isSeeding = false }
        let store = HKHealthStore()
        let shareTypes: Set<HKSampleType> = [
            HKQuantityType(.stepCount),
            HKQuantityType(.activeEnergyBurned),
            HKQuantityType(.restingHeartRate),
            HKQuantityType(.heartRate),
            HKQuantityType(.heartRateVariabilitySDNN),
            HKQuantityType(.distanceWalkingRunning),
            HKCategoryType(.sleepAnalysis),
            HKObjectType.workoutType(),
        ]
        // Read set MUST be the data source's full read set — the
        // Connect gate polls `statusForAuthorizationRequest` for
        // exactly those types, and one never-requested type keeps it
        // stuck on "shouldRequest" forever. Idempotent: re-runs show
        // no sheet once everything's been asked.
        do {
            try await store.requestAuthorization(
                toShare: shareTypes,
                read: HealthKitDataSource.readTypes
            )
        } catch {
            return
        }

        // Writes only happen once per simulator install.
        guard !UserDefaults.standard.bool(forKey: seededDefaultsKey) else { return }
        // What an earlier version of this wrote.
        for type in shareTypes {
            _ = try? await store.deleteObjects(of: type, predicate: HKQuery.predicateForObjects(from: .default()))
        }

        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        var samples: [HKSample] = []

        for offset in 0..<150 {
            guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }

            // Steps spread across the day (deterministic per-day figure).
            let steps = 7_400 + (offset % 7) * 620 - offset * 14
            samples.append(HKQuantitySample(
                type: HKQuantityType(.stepCount),
                quantity: HKQuantity(unit: .count(), doubleValue: Double(steps)),
                start: day.addingTimeInterval(8 * 3600),
                end: day.addingTimeInterval(20 * 3600)
            ))

            // Active energy.
            let kcal = 410 + (offset % 7) * 35
            samples.append(HKQuantitySample(
                type: HKQuantityType(.activeEnergyBurned),
                quantity: HKQuantity(unit: .kilocalorie(), doubleValue: Double(kcal)),
                start: day.addingTimeInterval(8 * 3600),
                end: day.addingTimeInterval(20 * 3600)
            ))

            // Resting heart rate + HRV (morning discrete readings).
            samples.append(HKQuantitySample(
                type: HKQuantityType(.restingHeartRate),
                quantity: HKQuantity(unit: HKUnit.count().unitDivided(by: .minute()), doubleValue: Double(56 + offset % 4 + offset / 50)),
                start: day.addingTimeInterval(7 * 3600),
                end: day.addingTimeInterval(7 * 3600 + 60)
            ))
            samples.append(HKQuantitySample(
                type: HKQuantityType(.heartRateVariabilitySDNN),
                quantity: HKQuantity(unit: .secondUnit(with: .milli), doubleValue: Double(42 + offset % 7 * 2)),
                start: day.addingTimeInterval(7 * 3600),
                end: day.addingTimeInterval(7 * 3600 + 60)
            ))

            // Sleep: 11:10 PM previous day → ~7 AM, so it attributes to
            // this wake-day (the rule HealthMath pins).
            let sleepStart = day.addingTimeInterval(-(50 * 60) - 3600)   // 22:10 the night before... adjusted below
            let bedtime = cal.date(byAdding: .minute, value: -(7 * 60 + 50 - (offset % 7) * 6 - (offset > 30 ? 25 : 0)), to: day.addingTimeInterval(7 * 3600)) ?? sleepStart
            samples.append(HKCategorySample(
                type: HKCategoryType(.sleepAnalysis),
                value: HKCategoryValueSleepAnalysis.asleepCore.rawValue,
                start: bedtime,
                end: day.addingTimeInterval(7 * 3600)
            ))
        }

        do {
            try await store.save(samples)
        } catch {
            return
        }

        // Workouts need HKWorkoutBuilder (the direct HKWorkout init is
        // deprecated). Three sessions across the week.
        let workoutSpecs: [(type: HKWorkoutActivityType, daysAgo: Int, startHour: Double, minutes: Double, kcal: Double, meters: Double?)] = [
            (.traditionalStrengthTraining, 0, 7.0, 46, 210, nil),
            (.running, 2, 6.5, 32, 335, 5_150),
            (.walking, 4, 18.0, 27, 120, 2_400),
        ]
        for spec in workoutSpecs {
            guard let day = cal.date(byAdding: .day, value: -spec.daysAgo, to: today) else { continue }
            let start = day.addingTimeInterval(spec.startHour * 3600)
            let end = start.addingTimeInterval(spec.minutes * 60)
            let config = HKWorkoutConfiguration()
            config.activityType = spec.type
            let builder = HKWorkoutBuilder(healthStore: store, configuration: config, device: nil)
            do {
                try await builder.beginCollection(at: start)
                var workoutSamples: [HKSample] = [
                    HKQuantitySample(
                        type: HKQuantityType(.activeEnergyBurned),
                        quantity: HKQuantity(unit: .kilocalorie(), doubleValue: spec.kcal),
                        start: start,
                        end: end
                    )
                ]
                if let meters = spec.meters {
                    workoutSamples.append(HKQuantitySample(
                        type: HKQuantityType(.distanceWalkingRunning),
                        quantity: HKQuantity(unit: .meter(), doubleValue: meters),
                        start: start,
                        end: end
                    ))
                }
                let beat = HKUnit.count().unitDivided(by: .minute())
                for step in 0..<Int(spec.minutes * 2) {
                    // Warms up, then goes up and down with each effort.
                    let bpm = min(1, Double(step) / 16) * 52 + 84 + sin(Double(step) / 4) * 18
                    let at = start.addingTimeInterval(Double(step) * 30)
                    workoutSamples.append(HKQuantitySample(
                        type: HKQuantityType(.heartRate), quantity: HKQuantity(unit: beat, doubleValue: bpm), start: at, end: at
                    ))
                }
                try await builder.addSamples(workoutSamples)
                try await builder.endCollection(at: end)
                _ = try await builder.finishWorkout()
            } catch {
                continue
            }
        }

        UserDefaults.standard.set(true, forKey: seededDefaultsKey)
    }
}
#endif

// MARK: - HealthKit implementation

final class HealthKitDataSource: HealthDataSource {

    private let store = HKHealthStore()

    var isHealthDataAvailable: Bool {
        HKHealthStore.isHealthDataAvailable()
    }

    /// Everything the dashboard reads. Read-only — no share types.
    /// Static so the DEBUG seeder can request the SAME read set — the
    /// connection gate asks `statusForAuthorizationRequest` about this
    /// exact set, and any type missing from a prior request keeps it
    /// answering "shouldRequest" (the Connect card would never clear).
    nonisolated static let readTypes = coreTypes.union([HKQuantityType(.heartRate)])

    nonisolated private static let coreTypes: Set<HKObjectType> = [
        HKQuantityType(.stepCount),
        HKQuantityType(.activeEnergyBurned),
        HKQuantityType(.appleExerciseTime),
        HKQuantityType(.restingHeartRate),
        HKQuantityType(.heartRateVariabilitySDNN),
        HKCategoryType(.sleepAnalysis),
        HKObjectType.workoutType(),
    ]

    private var readTypes: Set<HKObjectType> { Self.readTypes }

    func connectionState() async -> HealthConnectionState {
        guard isHealthDataAvailable else { return .unavailable }
        do {
            let status = try await store.statusForAuthorizationRequest(toShare: [], read: Self.coreTypes)
            return status == .unnecessary ? .connected : .needsRequest
        } catch {
            return .needsRequest
        }
    }

    func needsHeartRateRequest() async -> Bool {
        (try? await store.statusForAuthorizationRequest(toShare: [], read: readTypes)) == .shouldRequest
    }

    func requestAuthorization() async throws {
        try await store.requestAuthorization(toShare: [], read: readTypes)
    }

    // MARK: Metrics

    func metrics(days: Int, endingOn: Date) async throws -> [HealthDayMetrics] {
        let cal = Calendar.current
        let endDay = cal.startOfDay(for: endingOn)
        guard let startDay = cal.date(byAdding: .day, value: -(days - 1), to: endDay),
              let exclusiveEnd = cal.date(byAdding: .day, value: 1, to: endDay)
        else { return [] }

        // Fire the independent reads concurrently.
        async let steps = sumByDay(.stepCount, unit: .count(), start: startDay, end: exclusiveEnd)
        async let energy = sumByDay(.activeEnergyBurned, unit: .kilocalorie(), start: startDay, end: exclusiveEnd)
        async let exercise = sumByDay(.appleExerciseTime, unit: .minute(), start: startDay, end: exclusiveEnd)
        async let rhr = averageByDay(.restingHeartRate, unit: HKUnit.count().unitDivided(by: .minute()), start: startDay, end: exclusiveEnd)
        async let hrv = averageByDay(.heartRateVariabilitySDNN, unit: .secondUnit(with: .milli), start: startDay, end: exclusiveEnd)
        // Sleep sessions cross midnight — widen the sample window a day
        // back so a night starting yesterday 11 PM lands in the range.
        async let sleep = sleepByDay(
            start: cal.date(byAdding: .day, value: -1, to: startDay) ?? startDay,
            end: exclusiveEnd
        )

        let (stepsByDay, energyByDay, exerciseByDay, rhrByDay, hrvByDay, sleepByDay) =
            try await (steps, energy, exercise, rhr, hrv, sleep)

        var result: [HealthDayMetrics] = []
        var cursor = startDay
        while cursor <= endDay {
            result.append(HealthDayMetrics(
                day: cursor,
                steps: stepsByDay[cursor].map { Int($0.rounded()) },
                activeEnergyKcal: energyByDay[cursor],
                exerciseMinutes: exerciseByDay[cursor].map { Int($0.rounded()) },
                restingHeartRate: rhrByDay[cursor],
                hrvMs: hrvByDay[cursor],
                sleepHours: sleepByDay.hours[cursor],
                night: sleepByDay.nights[cursor]
            ))
            guard let next = cal.date(byAdding: .day, value: 1, to: cursor) else { break }
            cursor = next
        }
        return result
    }

    /// Day-bucketed cumulative sum. Statistics queries merge overlapping
    /// sources (iPhone + Watch) by HealthKit's priority rules — no
    /// double-counting.
    private func sumByDay(
        _ id: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async throws -> [Date: Double] {
        try await statisticsByDay(id, options: .cumulativeSum, start: start, end: end) { stats in
            stats.sumQuantity()?.doubleValue(for: unit)
        }
    }

    private func averageByDay(
        _ id: HKQuantityTypeIdentifier,
        unit: HKUnit,
        start: Date,
        end: Date
    ) async throws -> [Date: Double] {
        try await statisticsByDay(id, options: .discreteAverage, start: start, end: end) { stats in
            stats.averageQuantity()?.doubleValue(for: unit)
        }
    }

    private func statisticsByDay(
        _ id: HKQuantityTypeIdentifier,
        options: HKStatisticsOptions,
        start: Date,
        end: Date,
        extract: @escaping (HKStatistics) -> Double?
    ) async throws -> [Date: Double] {
        let cal = Calendar.current
        let predicate = HKSamplePredicate.quantitySample(
            type: HKQuantityType(id),
            predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        )
        let descriptor = HKStatisticsCollectionQueryDescriptor(
            predicate: predicate,
            options: options,
            anchorDate: cal.startOfDay(for: start),
            intervalComponents: DateComponents(day: 1)
        )
        let collection = try await descriptor.result(for: store)
        var byDay: [Date: Double] = [:]
        collection.enumerateStatistics(from: start, to: end) { stats, _ in
            if let value = extract(stats) {
                byDay[cal.startOfDay(for: stats.startDate)] = value
            }
        }
        return byDay
    }

    private func sleepByDay(start: Date, end: Date) async throws -> (hours: [Date: Double], nights: [Date: HealthNight]) {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.categorySample(
                type: HKCategoryType(.sleepAnalysis),
                predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: [])
            )],
            sortDescriptors: [SortDescriptor(\.startDate)]
        )
        let samples = try await descriptor.result(for: store)
        let asleepValues = Set(HKCategoryValueSleepAnalysis.allAsleepValues.map(\.rawValue))
        let mapped = samples.map { sample in
            HealthMath.SleepSample(
                start: sample.startDate,
                end: sample.endDate,
                sourceId: sample.sourceRevision.source.bundleIdentifier,
                isAsleep: asleepValues.contains(sample.value)
            )
        }
        return (HealthMath.sleepHoursByDay(mapped), HealthMath.nights(mapped))
    }

    // MARK: Workouts

    func workouts(from start: Date, to end: Date) async throws -> [HealthWorkout] {
        let descriptor = HKSampleQueryDescriptor(
            predicates: [.workout(
                HKQuery.predicateForSamples(withStart: start, end: end, options: [])
            )],
            sortDescriptors: [SortDescriptor(\.startDate, order: .reverse)]
        )
        let workouts = try await descriptor.result(for: store)
        var result: [HealthWorkout] = []
        for workout in workouts {
            let presentation = HealthMath.activityPresentation(rawValue: workout.workoutActivityType.rawValue)
            let energy = workout.statistics(for: HKQuantityType(.activeEnergyBurned))?
                .sumQuantity()?
                .doubleValue(for: .kilocalorie())
            let distance = workout.statistics(for: HKQuantityType(.distanceWalkingRunning))?
                .sumQuantity()?
                .doubleValue(for: .meter())
                ?? workout.statistics(for: HKQuantityType(.distanceCycling))?
                    .sumQuantity()?
                    .doubleValue(for: .meter())
            let isWatch = workout.sourceRevision.productType?.hasPrefix("Watch") == true
            let heart = await heartRate(during: workout)
            result.append(HealthWorkout(
                id: workout.uuid,
                activityName: presentation.name,
                systemImage: presentation.systemImage,
                start: workout.startDate,
                end: workout.endDate,
                energyKcal: energy,
                distanceMeters: distance,
                // A watch's own source is named after its owner.
                sourceName: isWatch ? "Apple Watch" : workout.sourceRevision.source.name,
                isFromWatch: isWatch,
                averageHeartRate: heart?.average,
                maxHeartRate: heart?.max,
                heartRates: heart?.steps
            ))
        }
        return result
    }

    /// Read by time instead of from the workout: some apps save their heart
    /// rate without attaching it. `nil` when there's none, or no permission.
    private func heartRate(during workout: HKWorkout) async -> (average: Double, max: Double, steps: [Int]?)? {
        let (start, end) = (workout.startDate, workout.endDate)
        guard end > start else { return nil }
        let bpm = HKUnit.count().unitDivided(by: .minute())
        let predicate = HKSamplePredicate.quantitySample(
            type: HKQuantityType(.heartRate),
            predicate: HKQuery.predicateForSamples(withStart: start, end: end, options: .strictStartDate)
        )
        guard let stats = try? await HKStatisticsQueryDescriptor(
            predicate: predicate, options: [.discreteAverage, .discreteMax]
        ).result(for: store),
              let average = stats.averageQuantity()?.doubleValue(for: bpm),
              let max = stats.maximumQuantity()?.doubleValue(for: bpm) else { return nil }

        let seconds = Swift.max(60, Int((end.timeIntervalSince(start) / 32).rounded(.up)))
        var steps: [Int] = []
        if let collection = try? await HKStatisticsCollectionQueryDescriptor(
            predicate: predicate, options: .discreteAverage,
            anchorDate: start, intervalComponents: DateComponents(second: seconds)
        ).result(for: store) {
            collection.enumerateStatistics(from: start, to: end) { stats, _ in
                if let value = stats.averageQuantity()?.doubleValue(for: bpm) { steps.append(Int(value.rounded())) }
            }
        }
        return (average, max, steps.count >= 4 ? steps : nil)
    }
}
