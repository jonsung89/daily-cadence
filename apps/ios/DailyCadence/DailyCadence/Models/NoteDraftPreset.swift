import Foundation

/// A pre-configured starting point for the note editor.
///
/// Carries enough state to bootstrap a fresh `NoteDraftStore` into
/// "ready to be saved as X kind of note" without having to mutate the
/// shared draft singleton. Used by the FAB → Reminder flow to land
/// the user on the editor with `appointment` type + tomorrow 9:00 AM
/// + cascade offsets pre-applied — so the first thing they do is
/// type a title rather than configure four other fields.
///
/// Future entry points (Recurring template, Quick capture from a
/// notification action, etc.) can ship more presets without touching
/// the editor's core init shape — just add another static.
struct NoteDraftPreset: Hashable, Sendable {
    let noteType: NoteType
    let occurredAt: Date

    /// FAB → Reminder preset. Appointment type, scheduled for
    /// **tomorrow at 9:00 AM** in the user's local calendar.
    /// `ReminderOffsetCascade` will fill `notificationOffsets`
    /// when this preset is applied to a draft store; the cascade
    /// for "1 day away" is `[1 day before, 1 hour before]`.
    ///
    /// Tomorrow 9 AM is the common-case sweet spot — far enough out
    /// that "1 day before" still has time to fire, recognizable as
    /// "the start of an ordinary day," and easy for the user to nudge
    /// forward via the date picker if their actual event is later.
    static var reminder: NoteDraftPreset {
        let cal = Calendar.current
        let tomorrow = cal.date(byAdding: .day, value: 1, to: .now) ?? .now
        let tomorrowAtNine = cal.date(
            bySettingHour: 9,
            minute: 0,
            second: 0,
            of: tomorrow
        ) ?? tomorrow
        return NoteDraftPreset(
            noteType: .appointment,
            occurredAt: tomorrowAtNine
        )
    }
}
