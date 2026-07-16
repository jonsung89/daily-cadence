import Foundation
import Testing
@testable import DailyCadence

/// Asserts the slug↔case contract between the Supabase `note_types` rows
/// (system seeds in `supabase/migrations/*.sql`) and the iOS `NoteType`
/// enum. Migrations seed slugs by string; iOS resolves them via
/// `NoteType(rawValue:)`. A typo on either side breaks the bridge
/// silently in production — these tests catch it in CI.
struct NoteTypeTests {

    @Test func appointmentSlugResolvesToCase() {
        #expect(NoteType(rawValue: "appointment") == .appointment)
        #expect(NoteType.appointment.title == "Appointment")
        #expect(NoteType.appointment.systemImage == "calendar.badge.clock")
    }

    @Test func milestoneSlugResolvesToCase() {
        #expect(NoteType(rawValue: "milestone") == .milestone)
        #expect(NoteType.milestone.title == "Milestone")
        #expect(NoteType.milestone.systemImage == "sparkles")
    }

    @Test func newCasesAreTextEditorPickable() {
        // The FAB → Reminder action defaults the editor to `.appointment`;
        // both new types must be selectable from the editor's type picker.
        // Only `.media` is excluded (auto-assigned by MediaNoteEditorScreen).
        #expect(NoteType.textEditorPickable.contains(.appointment))
        #expect(NoteType.textEditorPickable.contains(.milestone))
        #expect(!NoteType.textEditorPickable.contains(.media))
    }
}
