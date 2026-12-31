import Foundation
import Testing
@testable import DailyCadence

/// Coverage for the FAB presets (Reminder, Workout) and
/// `NoteDraftStore.applyPreset`. The preset is the seam between "user
/// tapped X in the FAB" and "editor rendered with the right defaults";
/// tests pin the contract so a future preset addition or default-shift
/// surfaces here.
@MainActor
struct NoteDraftPresetTests {

    private func makePreset(occurredAt: Date?) -> NoteDraftPreset {
        NoteDraftPreset(
            noteType: .appointment,
            occurredAt: occurredAt,
            titleSeed: nil,
            navTitle: "New reminder"
        )
    }

    @Test func reminderPresetUsesReminderType() {
        #expect(NoteDraftPreset.reminder.noteType == .reminder)
        // A dentist visit starts at the same time, as its own type.
        let visit = NoteDraftPreset.log(.appointment)
        #expect(visit.noteType == .appointment && visit.occurredAt == NoteDraftPreset.reminder.occurredAt)
    }

    @Test func reminderPresetSchedulesTomorrowAtNine() throws {
        let preset = NoteDraftPreset.reminder
        let occurredAt = try #require(preset.occurredAt)
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: occurredAt)
        #expect(comps.hour == 9)
        #expect(comps.minute == 0)
        // Day = today + 1 (in the user's calendar).
        let expectedTomorrow = cal.date(byAdding: .day, value: 1, to: .now) ?? .now
        #expect(cal.isDate(occurredAt, inSameDayAs: expectedTomorrow))
    }

    @Test func applyPresetSetsTypeAndDate() {
        let store = NoteDraftStore()
        let date = Date(timeIntervalSinceNow: 86_400 * 3)  // 3 days from now
        store.applyPreset(makePreset(occurredAt: date))

        #expect(store.selectedType == .appointment)
        #expect(store.occurredAt == date)
        #expect(store.userEditedOffsets == false)
    }

    @Test func applyPresetClearsPriorState() {
        // Simulate a partially-typed previous-session draft; the preset
        // path must wipe it so a Reminder doesn't carry a stale Note's
        // title / tags / repeat rule into the new session.
        let store = NoteDraftStore()
        store.title = "Some prior text"
        store.tags = ["dental"]
        store.repeatRule = RepeatRule(kind: .yearly)
        store.userEditedOffsets = true
        store.notificationOffsets = [60, 0]

        let date = Date(timeIntervalSinceNow: 86_400)
        store.applyPreset(makePreset(occurredAt: date))

        #expect(store.title == "")
        #expect(store.tags.isEmpty)
        #expect(store.repeatRule == nil)
        #expect(store.userEditedOffsets == false)
    }

    @Test func applyPresetSeedsCascadeOffsets() {
        let store = NoteDraftStore()
        // 3 days from now → cascade is `[1d, 1h]` = `[1440, 60]`.
        let date = Date(timeIntervalSinceNow: 86_400 * 3)
        store.applyPreset(makePreset(occurredAt: date))
        #expect(store.notificationOffsets == [1440, 60])
    }

    @Test func applyPresetUserEditedOffsetsStaysFalse() {
        // The cascade-seeded offsets are *suggestions*, not user choices.
        // `userEditedOffsets` must stay false so a subsequent date
        // adjustment in the editor re-suggests cleanly.
        let store = NoteDraftStore()
        store.applyPreset(NoteDraftPreset.reminder)
        #expect(store.userEditedOffsets == false)
    }

    // MARK: - Workout preset

    @Test func workoutPresetShape() {
        let preset = NoteDraftPreset.workout()
        #expect(preset.noteType == .workout)
        // No explicit schedule — the editor default ("viewed day at the
        // current time") applies, so backdated logging works.
        #expect(preset.occurredAt == nil)
        #expect(preset.navTitle == "New workout")
    }

    @Test func workoutPresetTitleFollowsTimeOfDay() throws {
        let cal = Calendar.current
        let cases: [(hour: Int, expected: String)] = [
            (6, "Morning workout"),
            (13, "Afternoon workout"),
            (18, "Evening workout"),
            (23, "Night workout"),
            (2, "Night workout"),
        ]
        for c in cases {
            let now = try #require(cal.date(bySettingHour: c.hour, minute: 0, second: 0, of: .now))
            let preset = NoteDraftPreset.workout(now: now, calendar: cal)
            #expect(preset.titleSeed == c.expected, "hour \(c.hour)")
        }
    }

    @Test func applyWorkoutPresetSeedsTitleAndNoOffsets() {
        let store = NoteDraftStore()
        store.title = "Stale note text"
        store.notificationOffsets = [60]

        store.applyPreset(NoteDraftPreset.workout())

        #expect(store.selectedType == .workout)
        #expect(store.title.hasSuffix("workout"))
        #expect(store.occurredAt == nil)
        // Not a reminder — no cascade seeding without a schedule.
        #expect(store.notificationOffsets.isEmpty)
    }

    /// Checked off on one day, written about after moving to another.
    @Test func writingAboutAGoalKeepsTheDayItWasDone() throws {
        let goal = Goal(name: "Read", counts: [.book]), calendar = Calendar.current
        let monday = try #require(calendar.date(byAdding: .day, value: -1, to: .now))
        let store = NoteDraftStore()
        store.applyPreset(.about(goal, on: monday, viewing: .now))
        #expect(store.occurredAt.map { calendar.isDate($0, inSameDayAs: monday) } == true)
        #expect(store.goals == [goal.id: true])
        #expect(NoteDraftPreset.about(goal, on: monday, viewing: monday).occurredAt == nil)
    }
}
