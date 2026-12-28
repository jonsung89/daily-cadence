import Foundation
import Testing
import UIKit
@testable import DailyCadence

/// Classes, effort, and a workout's start and end.
@MainActor
struct WorkoutActivityTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int, second: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
    }

    // MARK: - Times

    @Test func lengthRunsFromStartToTheNextTimeTheClockShowsTheEnd() {
        let start = date(27, 7, 2, second: 41)
        #expect(WorkoutTime.seconds(from: start, toClockTimeOf: date(27, 7, 54), calendar: calendar) == 52 * 60)
        #expect(WorkoutTime.seconds(from: start, toClockTimeOf: date(27, 7, 2), calendar: calendar) == 0)
        #expect(WorkoutTime.seconds(from: date(27, 23, 30), toClockTimeOf: date(27, 0, 15), calendar: calendar) == 45 * 60)
        #expect(WorkoutTime.end(start: start, seconds: 52 * 60, calendar: calendar) == date(27, 7, 54))
        #expect(WorkoutTime.end(start: start, seconds: 0, calendar: calendar) == nil)
    }

    @Test func aNewEndIsNowOnlyIfTheWorkoutCouldHaveJustFinished() {
        let start = date(27, 7, 0)
        #expect(WorkoutTime.suggestedSeconds(start: start, now: date(27, 7, 48, second: 20), calendar: calendar) == 48 * 60)
        #expect(WorkoutTime.suggestedSeconds(start: start, now: date(27, 7, 1), calendar: calendar) == 3600)
        #expect(WorkoutTime.suggestedSeconds(start: start, now: date(28, 9, 0), calendar: calendar) == 3600)
        #expect(WorkoutTime.suggestedSeconds(start: start, now: date(26, 9, 0), calendar: calendar) == 3600)
    }

    @Test func anEndEqualToTheStartIsNotSaved() throws {
        let draft = NoteDraftStore()
        draft.applyPreset(.workout())
        draft.workoutDurationSeconds = 0
        #expect(try #require(draft.makeNote(defaultDate: .now)).workoutDurationSeconds == nil)
    }

    // MARK: - Classes

    @Test func everyBuiltInClassHasItsIconAndOneName() {
        let all = WorkoutActivity.groups.flatMap(\.activities)
        for activity in all {
            #expect(UIImage(systemName: activity.systemImage) != nil, "\(activity.systemImage)")
        }
        #expect(Set(all.map { $0.name.lowercased() }).count == all.count)
        #expect(Set(WorkoutActivity.popular).isSubset(of: all.map(\.name)))
    }

    @Test func typedNamesMatchTheBuiltInOnes() {
        #expect(WorkoutActivity.name(from: "  hot   YOGA ") == "Hot yoga")
        #expect(WorkoutActivity.name(from: "Goat yoga") == "Goat yoga")
        #expect(WorkoutActivity.name(from: "   ") == nil)
    }

    @Test func theChoicesStartWithWhatTheUserDoes() {
        let names = WorkoutActivity.choices(recent: ["Goat yoga", "HIIT"], picked: "Golf")
        #expect(Array(names.prefix(3)) == ["Golf", "Goat yoga", "HIIT"])
        #expect(names.filter { $0 == "HIIT" }.count == 1)
        #expect(WorkoutActivity.choices(recent: [], picked: "Yoga") == WorkoutActivity.popular)
    }

    @Test func theTitleFollowsTheClassUntilTheUserWritesOne() {
        let draft = NoteDraftStore()
        draft.applyPreset(.workout())
        let seed = draft.title
        draft.occurredAt = .now
        draft.setActivity("Hot yoga")
        #expect(draft.title == "Hot yoga")
        draft.setActivity("Pilates")
        #expect(draft.title == "Pilates")
        draft.workoutEffort = .hard
        draft.setActivity(nil)
        #expect(draft.title == seed && draft.workoutEffort == nil)

        draft.title = "Date night"
        draft.setActivity("Dance")
        #expect(draft.title == "Date night")
    }

    @Test func aClassSurvivesEditingAndDrafts() throws {
        let draft = NoteDraftStore()
        draft.selectedType = .workout
        draft.setActivity("Hot yoga")
        draft.workoutEffort = .medium
        draft.title = ""
        #expect(draft.canSave && !draft.isEmpty)
        let note = try #require(draft.makeNote(defaultDate: .now))
        #expect(note.timelineTitle == "Hot yoga")

        let edited = NoteDraftStore()
        edited.populate(from: note)
        #expect(edited.workoutActivity == "Hot yoga" && edited.workoutEffort == .medium)

        let data = try JSONEncoder().encode(draft.contents)
        let restored = NoteDraftStore()
        restored.contents = try JSONDecoder().decode(NoteDraftStore.Contents.self, from: data)
        #expect(restored.workoutActivity == "Hot yoga" && restored.workoutEffort == .medium)
    }

    @Test func classesCanBeRepeated() {
        func yoga(_ daysAgo: Double) -> MockNote {
            MockNote(
                occurredAt: .now - daysAgo * 86_400, type: .workout, content: .text(title: "Hot yoga"),
                workoutDurationSeconds: 3600, workoutActivity: "Hot yoga", workoutEffort: .hard
            )
        }
        let history = WorkoutHistory(notes: [yoga(8), yoga(1)], before: .now)
        #expect(history.workouts.count == 1 && history.activities == ["Hot yoga"])
        #expect(history.workouts[0].workoutContents == WorkoutTime.length(3600))

        let draft = NoteDraftStore()
        draft.applyPreset(.workout())
        draft.repeatWorkout(history.workouts[0])
        #expect(draft.workoutActivity == "Hot yoga" && draft.title == "Hot yoga")
        #expect(draft.workoutEffort == nil && draft.workoutDurationSeconds == nil, "Not known until it's done")
    }
}
