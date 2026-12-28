import Foundation
import Testing
@testable import DailyCadence

/// Coverage for the chart aggregation math behind Screen 5. All inputs
/// pinned — `filter` takes an explicit `now`, so nothing here reads the
/// wall clock (see the inject-`now` rule from the Reminders v1 postmortem).
struct ExerciseProgressModelTests {

    private let cal = Calendar.current
    private let noteId = UUID()

    /// Sample at `daysAgo` days before the fixed anchor.
    private func sample(
        daysAgo: Int,
        reps: Int? = nil,
        weightKg: Double? = nil,
        durationS: Int? = nil,
        distanceM: Double? = nil,
        setIndex: Int = 1
    ) -> WorkoutSetSample {
        WorkoutSetSample(
            noteId: noteId,
            occurredAt: cal.date(byAdding: .day, value: -daysAgo, to: anchor)!,
            entryIndex: 1,
            setIndex: setIndex,
            reps: reps,
            weightKg: weightKg,
            durationSeconds: durationS,
            distanceMeters: distanceM
        )
    }

    /// Fixed anchor "now" — noon avoids DST-boundary weirdness when
    /// stepping days.
    private var anchor: Date {
        cal.date(bySettingHour: 12, minute: 0, second: 0, of: .now)!
    }

    // MARK: - dayPoints

    @Test func topSetPicksHeaviestPerDay() {
        let samples = [
            sample(daysAgo: 1, reps: 5, weightKg: 100, setIndex: 1),
            sample(daysAgo: 1, reps: 3, weightKg: 110, setIndex: 2),
            sample(daysAgo: 1, reps: 10, setIndex: 3),           // bodyweight — ignored
            sample(daysAgo: 3, reps: 5, weightKg: 95),
        ]
        let points = ExerciseProgressModel.dayPoints(samples, metric: .topSet)
        #expect(points.count == 2)
        // Sorted oldest → newest.
        #expect(points[0].value == 95)
        #expect(points[1].value == 110)
        #expect(points[1].reps == 3)
    }

    @Test func estOneRepMaxUsesEpleyBestOfDay() throws {
        let samples = [
            // 100×5 → est 116.7; 110×1 → est 110. Top-set metric would
            // say 110; est-1RM metric must say ~116.7.
            sample(daysAgo: 1, reps: 5, weightKg: 100, setIndex: 1),
            sample(daysAgo: 1, reps: 1, weightKg: 110, setIndex: 2),
        ]
        let points = ExerciseProgressModel.dayPoints(samples, metric: .estOneRepMax)
        let value = try #require(points.first?.value)
        #expect(abs(value - 116.666) < 0.01)
    }

    @Test func distanceSumsAcrossDaySets() {
        let samples = [
            sample(daysAgo: 2, distanceM: 3000, setIndex: 1),
            sample(daysAgo: 2, distanceM: 2000, setIndex: 2),
        ]
        let points = ExerciseProgressModel.dayPoints(samples, metric: .distance)
        #expect(points.count == 1)
        #expect(points[0].value == 5000)
    }

    @Test func daysWithoutMetricDropOut() {
        let samples = [
            sample(daysAgo: 1, durationS: 1800),          // cardio-only day
            sample(daysAgo: 2, reps: 5, weightKg: 80),
        ]
        let weightPoints = ExerciseProgressModel.dayPoints(samples, metric: .topSet)
        #expect(weightPoints.count == 1)
        let distancePoints = ExerciseProgressModel.dayPoints(samples, metric: .distance)
        #expect(distancePoints.isEmpty)  // duration alone isn't distance
    }

    // MARK: - filter

    @Test func rangeFilterKeepsWindow() {
        let samples = [
            sample(daysAgo: 5, weightKg: 100),
            sample(daysAgo: 45, weightKg: 95),
            sample(daysAgo: 200, weightKg: 90),
        ]
        #expect(ExerciseProgressModel.filter(samples, range: .oneMonth, now: anchor).count == 1)
        #expect(ExerciseProgressModel.filter(samples, range: .threeMonths, now: anchor).count == 2)
        #expect(ExerciseProgressModel.filter(samples, range: .all, now: anchor).count == 3)
    }

    // MARK: - What can be charted

    @Test func metricsFollowWhatWasLogged() {
        typealias Model = ExerciseProgressModel
        #expect(Model.availableMetrics([sample(daysAgo: 1, durationS: 1800, distanceM: 5000)]) == [.distance, .duration])
        #expect(Model.availableMetrics([sample(daysAgo: 1, durationS: 60)]) == [.duration], "A plank")
        #expect(Model.availableMetrics([sample(daysAgo: 1, reps: 12)]) == [.mostReps], "Pull-ups")
        #expect(Model.availableMetrics([
            sample(daysAgo: 1, durationS: 1800),
            sample(daysAgo: 2, reps: 5, weightKg: 100),
        ]) == [.topSet, .estOneRepMax])
        #expect(Model.availableMetrics([]).isEmpty)
    }

    @Test func timedAndBodyweightExercisesHavePoints() {
        let planks = [sample(daysAgo: 1, durationS: 60), sample(daysAgo: 1, durationS: 45, setIndex: 2)]
        #expect(ExerciseProgressModel.dayPoints(planks, metric: .duration).map(\.value) == [105])
        let pullUps = [sample(daysAgo: 1, reps: 8), sample(daysAgo: 1, reps: 11, setIndex: 2)]
        #expect(ExerciseProgressModel.dayPoints(pullUps, metric: .mostReps).map(\.value) == [11])
    }

    // MARK: - stats

    @Test func statsComputeAcrossFullHistory() throws {
        let samples = [
            sample(daysAgo: 30, reps: 5, weightKg: 107.5),   // heaviest, est 125.4
            sample(daysAgo: 1, reps: 5, weightKg: 100, setIndex: 1),
            sample(daysAgo: 1, reps: 5, weightKg: 95, setIndex: 2),
        ]
        let stats = ExerciseProgressModel.stats(samples)
        #expect(stats.heaviestKg == 107.5)
        #expect(stats.heaviestReps == 5)
        #expect(stats.daysLogged == 2)
        // Last session's top set is 100 (not the all-time 107.5).
        #expect(stats.lastTopSetKg == 100)
        let est = try #require(stats.bestEstOneRepMaxKg)
        #expect(abs(est - 107.5 * (1 + 5.0 / 30.0)) < 0.01)
    }

    // MARK: - recent rows

    @Test func recentRowsGroupByDayNewestFirst() {
        let samples = [
            sample(daysAgo: 3, reps: 5, weightKg: 95, setIndex: 1),
            sample(daysAgo: 3, reps: 5, weightKg: 100, setIndex: 2),
            sample(daysAgo: 1, reps: 8, weightKg: 80),
        ]
        let rows = ExerciseProgressModel.recentRows(samples)
        #expect(rows.count == 2)
        #expect(rows[0].topSetKg == 80)      // newest day first
        #expect(rows[1].topSetKg == 100)     // day's top of two sets
        #expect(rows[1].setCount == 2)
    }

    @Test func recentRowsRespectLimit() {
        let samples = (1...15).map { sample(daysAgo: $0, reps: 5, weightKg: 100) }
        #expect(ExerciseProgressModel.recentRows(samples, limit: 10).count == 10)
    }
}
