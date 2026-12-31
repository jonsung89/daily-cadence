import Foundation
import Testing
@testable import DailyCadence

/// Pure Health aggregation rules. The HealthKit queries themselves need
/// a real health store (verified on simulator/device); these pin the
/// logic that decides what those queries' results MEAN.
struct HealthMathTests {

    private let cal = Calendar.current

    private func date(_ day: Int, hour: Int, minute: Int = 0) -> Date {
        // Fixed July 2026 anchor days (matches the repo's current-month
        // test convention; absolute values don't matter, spacing does).
        cal.date(from: DateComponents(year: 2026, month: 7, day: day, hour: hour, minute: minute))!
    }

    // MARK: - Sleep bucketing

    @Test func sleepAttributesToWakeDay() {
        // 11 PM day 20 → 7 AM day 21: belongs to day 21.
        let samples = [
            HealthMath.SleepSample(
                start: date(20, hour: 23),
                end: date(21, hour: 7),
                sourceId: "com.apple.health",
                isAsleep: true
            )
        ]
        let byDay = HealthMath.sleepHoursByDay(samples, calendar: cal)
        let day21 = cal.startOfDay(for: date(21, hour: 12))
        #expect(byDay.count == 1)
        #expect(abs((byDay[day21] ?? 0) - 8.0) < 0.001)
    }

    @Test func sleepStagesBeforeMidnightCountTowardTheSameNight() {
        // A watch writes one night as many samples.
        let samples = [
            HealthMath.SleepSample(start: date(20, hour: 22), end: date(20, hour: 23, minute: 30), sourceId: "watch", isAsleep: true),
            HealthMath.SleepSample(start: date(20, hour: 23, minute: 30), end: date(21, hour: 6), sourceId: "watch", isAsleep: true),
        ]
        let byDay = HealthMath.sleepHoursByDay(samples, calendar: cal)
        #expect(byDay == [cal.startOfDay(for: date(21, hour: 12)): 8.0])
    }

    @Test func overlappingSamplesFromOneSourceCountOnce() {
        let samples = [
            HealthMath.SleepSample(start: date(20, hour: 23), end: date(21, hour: 7), sourceId: "ring", isAsleep: true),
            HealthMath.SleepSample(start: date(21, hour: 1), end: date(21, hour: 3), sourceId: "ring", isAsleep: true),
            HealthMath.SleepSample(start: date(21, hour: 6), end: date(21, hour: 8), sourceId: "ring", isAsleep: true),
        ]
        #expect(HealthMath.sleepHoursByDay(samples, calendar: cal) == [cal.startOfDay(for: date(21, hour: 12)): 9.0])
    }

    @Test func multiSourceTakesMaxNotSum() {
        // WHOOP and Watch both recorded the same night. Watch says 7 h
        // (two segments), WHOOP says 7.5 h. Report 7.5 — never 14.5.
        let samples = [
            HealthMath.SleepSample(start: date(20, hour: 23), end: date(21, hour: 3), sourceId: "watch", isAsleep: true),
            HealthMath.SleepSample(start: date(21, hour: 3, minute: 30), end: date(21, hour: 6, minute: 30), sourceId: "watch", isAsleep: true),
            HealthMath.SleepSample(start: date(20, hour: 23), end: date(21, hour: 6, minute: 30), sourceId: "whoop", isAsleep: true),
        ]
        let byDay = HealthMath.sleepHoursByDay(samples, calendar: cal)
        let day21 = cal.startOfDay(for: date(21, hour: 12))
        #expect(abs((byDay[day21] ?? 0) - 7.5) < 0.001)
    }

    @Test func awakeSamplesExcluded() {
        let samples = [
            HealthMath.SleepSample(start: date(20, hour: 23), end: date(21, hour: 6), sourceId: "watch", isAsleep: true),
            HealthMath.SleepSample(start: date(21, hour: 2), end: date(21, hour: 3), sourceId: "watch", isAsleep: false),
        ]
        let byDay = HealthMath.sleepHoursByDay(samples, calendar: cal)
        let day21 = cal.startOfDay(for: date(21, hour: 12))
        #expect(abs((byDay[day21] ?? 0) - 7.0) < 0.001)
    }

    @Test func twoNightsBucketSeparately() {
        let samples = [
            HealthMath.SleepSample(start: date(19, hour: 23), end: date(20, hour: 6), sourceId: "w", isAsleep: true),
            HealthMath.SleepSample(start: date(20, hour: 23), end: date(21, hour: 5), sourceId: "w", isAsleep: true),
        ]
        let byDay = HealthMath.sleepHoursByDay(samples, calendar: cal)
        #expect(byDay.count == 2)
    }

    // MARK: - Activity presentation

    @Test func knownActivitiesMapToNames() {
        // Raw values from HKWorkoutActivityType: 37 running, 52 walking,
        // 50 traditionalStrengthTraining.
        #expect(HealthMath.activityPresentation(rawValue: 37).name == "Run")
        #expect(HealthMath.activityPresentation(rawValue: 52).name == "Walk")
        #expect(HealthMath.activityPresentation(rawValue: 50).name == "Strength")
    }

    @Test func unknownActivityFallsBack() {
        let fallback = HealthMath.activityPresentation(rawValue: 9999)
        #expect(fallback.name == "Workout")
        #expect(fallback.systemImage == "figure.mixed.cardio")
    }
}
