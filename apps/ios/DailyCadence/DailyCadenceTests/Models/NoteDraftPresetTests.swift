import Foundation
import Testing
@testable import DailyCadence

/// Coverage for the FAB → Reminder preset and `NoteDraftStore.applyPreset`.
/// The preset is the seam between "user tapped Reminder" and "editor
/// rendered with the right defaults"; tests pin the contract so a future
/// preset addition or default-shift surfaces here.
@MainActor
struct NoteDraftPresetTests {

    @Test func reminderPresetUsesAppointmentType() {
        #expect(NoteDraftPreset.reminder.noteType == .appointment)
    }

    @Test func reminderPresetSchedulesTomorrowAtNine() {
        let preset = NoteDraftPreset.reminder
        let cal = Calendar.current
        let comps = cal.dateComponents([.hour, .minute], from: preset.occurredAt)
        #expect(comps.hour == 9)
        #expect(comps.minute == 0)
        // Day = today + 1 (in the user's calendar).
        let expectedTomorrow = cal.date(byAdding: .day, value: 1, to: .now) ?? .now
        #expect(cal.isDate(preset.occurredAt, inSameDayAs: expectedTomorrow))
    }

    @Test func applyPresetSetsTypeAndDate() {
        let store = NoteDraftStore()
        let date = Date(timeIntervalSinceNow: 86_400 * 3)  // 3 days from now
        let preset = NoteDraftPreset(noteType: .appointment, occurredAt: date)
        store.applyPreset(preset)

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
        store.applyPreset(NoteDraftPreset(noteType: .appointment, occurredAt: date))

        #expect(store.title == "")
        #expect(store.tags.isEmpty)
        #expect(store.repeatRule == nil)
        #expect(store.userEditedOffsets == false)
    }

    @Test func applyPresetSeedsCascadeOffsets() {
        let store = NoteDraftStore()
        // 3 days from now → cascade is `[1d, 1h]` = `[1440, 60]`.
        let date = Date(timeIntervalSinceNow: 86_400 * 3)
        store.applyPreset(NoteDraftPreset(noteType: .appointment, occurredAt: date))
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
}
