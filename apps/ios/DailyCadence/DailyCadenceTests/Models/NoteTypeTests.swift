import Foundation
import Testing
@testable import DailyCadence

/// Asserts the slug↔case contract between the Supabase `note_types` rows
/// (system seeds in `supabase/migrations/*.sql`) and the iOS `NoteType`
/// enum. Migrations seed slugs by string; iOS resolves them via
/// `NoteType(rawValue:)`. A typo on either side breaks the bridge
/// silently in production — these tests catch it in CI.
@MainActor
struct NoteTypeTests {

    @Test func appointmentSlugResolvesToCase() {
        #expect(NoteType(rawValue: "appointment") == .appointment)
        #expect(NoteType.appointment.title == "Appointment")
        #expect(NoteType.appointment.systemImage == "calendar.badge.clock")
    }

    @Test func reminderSlugResolvesToCase() {
        #expect(NoteType(rawValue: "reminder") == .reminder)
        #expect(NoteType.reminder.title == "Reminder")
        #expect(NoteType.textEditorPickable.contains(.reminder))
    }

    @Test func milestoneSlugResolvesToCase() {
        #expect(NoteType(rawValue: "milestone") == .milestone)
        #expect(NoteType.milestone.title == "Milestone")
        #expect(NoteType.milestone.systemImage == "sparkles")
    }

    @Test func newCasesAreTextEditorPickable() {
        // Both types must be selectable from the editor's type picker.
        // Only `.media` is excluded (auto-assigned by MediaNoteEditorScreen).
        #expect(NoteType.textEditorPickable.contains(.appointment))
        #expect(NoteType.textEditorPickable.contains(.milestone))
        #expect(!NoteType.textEditorPickable.contains(.media))
    }

    @Test func everyTypeSurvivesBeingStored() throws {
        let id = UUID()
        for type in NoteType.builtIn + [.custom(id)] {
            #expect(NoteType(rawValue: type.rawValue) == type)
            #expect(try JSONDecoder().decode(NoteType.self, from: JSONEncoder().encode(type)) == type)
        }
        #expect(Set(NoteType.builtIn.map(\.rawValue)).count == NoteType.builtIn.count)
        #expect(NoteType.custom(id).rawValue == "custom:\(id.uuidString.lowercased())")
        #expect(NoteType(rawValue: "custom:nope") == nil)
        let fromLater = try JSONDecoder().decode([NoteType].self, from: Data(#"["dream","meal"]"#.utf8))
        #expect(fromLater == [.general, .meal], "An unknown type doesn't cost the note")
    }

    @Test func aTypeWithoutARowIsAPlainNote() {
        let type = NoteType.custom(UUID())
        #expect(type.title == "Note" && type.systemImage == "note.text")
        #expect(NoteType.ordered(present: [type, .meal, .general]) == [.general, .meal, type])
    }
}
