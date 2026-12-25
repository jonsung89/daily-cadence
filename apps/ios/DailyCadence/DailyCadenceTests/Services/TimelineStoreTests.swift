import Foundation
import SwiftUI
import Testing
@testable import DailyCadence

/// Verifies `TimelineStore` reads/writes the notes array as expected.
/// The store is the source of truth for the Today timeline; if `add` doesn't
/// mutate the array, the editor flow silently drops new notes.
struct TimelineStoreTests {

    @Test @MainActor func currentDayInitialisedToStartOfToday() {
        // Phase F.1.2.midnight — `currentDay` is the observable source
        // of truth for "what is today" so views re-render at midnight.
        let store = TimelineStore(initialNotes: [])
        let expected = Calendar.current.startOfDay(for: .now)
        #expect(store.currentDay == expected,
                "currentDay should initialize to startOfDay(for: .now) so date-aware views render correctly on cold launch")
    }

    @Test @MainActor func isViewingTodayDerivesFromCurrentDay() {
        // Phase F.1.2.midnight — `isViewingToday` compares selectedDate
        // against the observed `currentDay` instead of calling
        // `Calendar.current.isDateInToday(_:)` directly. Verifying the
        // semantic: equality means "viewing today," anything else
        // means "viewing some other day."
        let store = TimelineStore(initialNotes: [])
        #expect(store.isViewingToday,
                "Fresh store with selectedDate == startOfDay(.now) should be viewing today")

        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: store.currentDay)!
        store.selectDate(yesterday)
        #expect(!store.isViewingToday,
                "After navigating to a previous day, isViewingToday must flip to false so the Today pill surfaces")
    }

    @Test @MainActor func dayCacheRehydratesNotesOnReturn() {
        // Phase F.1.2.daycache — navigating to a day that's been seen
        // before in this session should hydrate `notes` from the
        // in-memory cache so the empty state doesn't flash. The cache
        // is an initial-render hint, NOT a fetch-skip — `hasLoaded`
        // stays false on hydration so the background refetch still
        // fires and surgically merges any updates.
        let store = TimelineStore(initialNotes: [])
        let today = store.currentDay
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!

        // Add a note on today — populates the cache for today.
        let todayNote = MockNote(occurredAt: today, type: .mood, content: .text(title: "Today's note"))
        store.add(todayNote)
        #expect(store.notes.count == 1)

        // Navigate to yesterday: cache miss → empty.
        store.selectDate(yesterday)
        #expect(store.notes.isEmpty,
                "First visit to a never-loaded day should clear notes (cache miss)")

        // Return to today: cache HIT → notes restored, no empty flash.
        // hasLoaded stays false so the background refetch still runs.
        store.selectDate(today)
        #expect(store.notes.count == 1,
                "Returning to a previously-loaded day should hydrate notes from cache (no empty flash)")
        #expect(store.notes.first?.timelineTitle == "Today's note")
        #expect(!store.hasLoaded,
                "hasLoaded stays false on hydration so the background refetch still fires — cache is a render hint, not a fetch-skip")
    }

    @Test @MainActor func clearDayCacheDropsAllEntries() {
        // Phase F.1.2.daycache — `clearDayCache()` exists for future
        // auth-change wiring (so user A's cached days don't leak into
        // user B's session). Verifying the contract: after clear,
        // returning to a previously-cached day should NOT have its
        // notes hydrated.
        let store = TimelineStore(initialNotes: [])
        let today = store.currentDay
        store.add(MockNote(occurredAt: today, type: .mood, content: .text(title: "X")))

        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        store.selectDate(yesterday)
        store.selectDate(today)
        #expect(store.notes.count == 1, "Sanity check: round-trip rehydrates from cache")

        store.clearDayCache()
        store.selectDate(yesterday)
        store.selectDate(today)
        #expect(store.notes.isEmpty,
                "After clearDayCache(), returning to a previously-cached day should be a cache miss (notes empty until refetch)")
    }

    @Test @MainActor func refreshCurrentDayIsIdempotent() {
        // Same-day call → no-op. Prevents triggering needless animations
        // every time scenePhase becomes .active without a real day change.
        let store = TimelineStore(initialNotes: [])
        let before = store.currentDay
        store.refreshCurrentDay()
        #expect(store.currentDay == before,
                "Calling refreshCurrentDay when nothing has changed should leave currentDay alone")
    }

    @Test func initialNotesMatchInjectedSeed() {
        let seed = [
            MockNote(occurredAt: .now, type: .mood, content: .text(title: "Test")),
        ]
        let store = TimelineStore(initialNotes: seed)
        #expect(store.notes.count == 1)
        #expect(store.notes.first?.timelineTitle == "Test")
    }

    @Test func emptySeedYieldsEmptyStore() {
        let store = TimelineStore(initialNotes: [])
        #expect(store.notes.isEmpty)
    }

    @Test func addAppendsToTheEnd() {
        let store = TimelineStore(initialNotes: [])
        store.add(MockNote(occurredAt: .now, type: .workout, content: .text(title: "First")))
        store.add(MockNote(occurredAt: .now, type: .meal,    content: .text(title: "Second")))
        #expect(store.notes.count == 2)
        #expect(store.notes[0].timelineTitle == "First")
        #expect(store.notes[1].timelineTitle == "Second")
    }

    @Test func addPreservesContentVariant() {
        // The editor in Phase C only emits .text, but the store should
        // accept any Content variant since real notes (Phase D+) carry
        // stat/list/quote shapes too.
        let store = TimelineStore(initialNotes: [])
        store.add(MockNote(
            occurredAt: .now,
            type: .sleep,
            content: .stat(title: "Slept", value: "7h 30m", sub: nil)
        ))
        guard case let .stat(_, value, _) = store.notes.first?.content else {
            Issue.record("Stat content variant did not round-trip through the store")
            return
        }
        #expect(value == "7h 30m")
    }

    @Test func defaultInitYieldsEmptyAtRuntime() {
        // Phase F.0.2: production launches start empty so a fresh anon user
        // doesn't see other people's mock-seed notes flash on the timeline
        // before NotesRepository.load completes. SwiftUI Previews still seed
        // MockNotes.today via the XCODE_RUNNING_FOR_PREVIEWS env var, but
        // this test runs in xctest, not previews — so the default is empty.
        let store = TimelineStore()
        #expect(store.notes.isEmpty,
                "Default seed at runtime must be empty so first-launch users don't see fake notes flash")
    }

    /// 9, 10 and 11 AM on the day the store is showing.
    private func hour(_ hour: Int, on day: Date) -> Date {
        Calendar.current.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
    }

    @Test func addInsertsByOccurredAtAscending() {
        // Phase F.1.2.bug-fix — past-event notes (user picks an earlier
        // time when creating) used to append to the end and only land in
        // their chronological slot after an app refresh. The store now
        // sorts on add to match the server's `order("occurred_at",
        // ascending: true)`.
        let store = TimelineStore(initialNotes: [])
        let today = store.selectedDate
        store.add(MockNote(occurredAt: hour(10, on: today), type: .general, content: .text(title: "Ten AM")))
        store.add(MockNote(occurredAt: hour(11, on: today), type: .general, content: .text(title: "Eleven AM")))
        store.add(MockNote(occurredAt: hour(9, on: today),  type: .general, content: .text(title: "Nine AM (past)")))

        #expect(store.notes.map(\.timelineTitle) == ["Nine AM (past)", "Ten AM", "Eleven AM"],
                "A past-event note added last must sort into its chronological slot")
    }

    @Test func updateRepositionsWhenOccurredAtChanges() {
        // Editing the time of an existing note should move it to the
        // matching chronological slot — same invariant as `add`.
        let today = Calendar.current.startOfDay(for: .now)
        var note = MockNote(occurredAt: hour(12, on: today), type: .general, content: .text(title: "Noon"))
        let store = TimelineStore(initialNotes: [
            MockNote(occurredAt: hour(11, on: today), type: .general, content: .text(title: "Eleven AM")),
            note,
        ])
        note.occurredAt = hour(9, on: today)
        note.content = .text(title: "Moved to 9")
        store.update(note)

        #expect(store.notes.map(\.timelineTitle) == ["Moved to 9", "Eleven AM"])
    }

    // MARK: - Notes for other days

    @Test func aNoteForTomorrowStaysOffToday() {
        // The + menu's Reminder defaults to tomorrow at 9.
        let store = TimelineStore(initialNotes: [])
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: store.selectedDate)!
        store.add(MockNote(occurredAt: hour(9, on: tomorrow), type: .appointment, content: .text(title: "Dentist")))

        #expect(store.notes.isEmpty, "Tomorrow's reminder must not appear in today's list")
        #expect(store.notice == .savedToOtherDay(tomorrow), "The user is told where the note went")
    }

    @Test func movingANoteToAnotherDayTakesItOffThisOne() {
        let store = TimelineStore(initialNotes: [])
        let today = store.selectedDate
        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: today)!
        // Visit both days so both are loaded.
        store.selectDate(yesterday)
        store.add(MockNote(occurredAt: hour(8, on: yesterday), type: .meal, content: .text(title: "Eggs")))
        store.selectDate(today)
        var note = MockNote(occurredAt: hour(9, on: today), type: .mood, content: .text(title: "Moved"))
        store.add(note)
        #expect(store.notice == nil, "Saving to the day on screen needs no announcement")

        note.occurredAt = hour(9, on: yesterday)
        store.update(note)

        #expect(store.notes.isEmpty)
        #expect(store.notes(for: yesterday).map(\.timelineTitle) == ["Eggs", "Moved"])
    }

    @Test func editingANoteWhileAnotherDayIsShownStillSaves() {
        // Tapping a reminder banner mid-edit switches the day underneath
        // the open editor.
        let store = TimelineStore(initialNotes: [])
        let today = store.selectedDate
        var note = MockNote(occurredAt: hour(9, on: today), type: .general, content: .text(title: "Draft"))
        store.add(note)
        store.selectDate(Calendar.current.date(byAdding: .day, value: 3, to: today)!)

        note.content = .text(title: "Finished")
        store.update(note)

        #expect(store.notes(for: today).map(\.timelineTitle) == ["Finished"])
    }

    // MARK: - Status changes keep the rest of the note

    @Test func resolvingAReminderKeepsEveryOtherField() {
        let store = TimelineStore(initialNotes: [])
        var note = MockNote(
            occurredAt: hour(9, on: store.selectedDate),
            type: .workout,
            content: .text(title: "Leg day"),
            notificationOffsets: [60],
            tags: ["gym"],
            workoutEntries: [WorkoutEntry(exerciseId: UUID(), name: "Squat", sets: [WorkoutSet(reps: 5, weightKg: 100)])],
            workoutDurationSeconds: 3600,
            healthImportUUID: "abc"
        )
        note.pinnedAt = .now
        store.add(note)

        store.markCompleted(noteId: note.id)
        var done = store.notes[0]
        #expect(done.completedAt != nil)
        done.completedAt = nil
        #expect(done == note, "Only completedAt may change")

        store.markCancelled(noteId: note.id)
        #expect(store.notes[0].completedAt == nil && store.notes[0].cancelledAt != nil)
        store.clearReminderResolution(noteId: note.id)
        #expect(store.notes[0] == note)
    }

    @Test func doneUndoDoneKeepsOneNextOccurrence() {
        let store = TimelineStore(initialNotes: [])
        let today = store.selectedDate
        let tomorrow = Calendar.current.date(byAdding: .day, value: 1, to: today)!
        store.selectDate(tomorrow)  // loaded, so the next occurrence shows up there
        store.add(MockNote(occurredAt: hour(8, on: tomorrow), type: .meal, content: .text(title: "Eggs")))
        store.selectDate(today)
        let note = MockNote(
            occurredAt: today, type: .appointment, content: .text(title: "Vitamins"),
            notificationOffsets: [0], repeatRule: RepeatRule(kind: .daily)
        )
        store.add(note)

        store.markCompleted(noteId: note.id)
        store.clearReminderResolution(noteId: note.id)
        store.markCompleted(noteId: note.id)

        #expect(store.notes(for: tomorrow).filter { $0.timelineTitle == "Vitamins" }.count == 1)
    }

    @Test func deletingOffersAnUndoThatBringsTheNoteBack() {
        let store = TimelineStore(initialNotes: [])
        let note = MockNote(occurredAt: hour(9, on: store.selectedDate), type: .mood, content: .text(title: "Oops"))
        store.add(note)
        store.delete(noteId: note.id)
        #expect(store.notes.isEmpty)
        #expect(store.notice == .deleted(note))

        store.restore(note)
        #expect(store.notes == [note])
        #expect(store.notice == nil)
    }

    @Test func attributedMessagePreservesPerRunAttributes() {
        // Phase E.2 — message is AttributedString. A note's per-run font +
        // foreground color must round-trip through the store unchanged so
        // rich-text edits aren't silently flattened on save.
        var attributed = AttributedString("Hello world")
        // Style "world" with Playfair + cobalt-ish color.
        if let worldStart = attributed.range(of: "world") {
            attributed[worldStart].font = .custom("PlayfairDisplay-Regular", size: 16)
            attributed[worldStart].foregroundColor = .red
        }
        let store = TimelineStore(initialNotes: [])
        store.add(MockNote(
            occurredAt: .now,
            type: .mood,
            content: .text(title: "Rich", message: attributed)
        ))

        // Phase E.5.18 — `.text` content body is a `[TextBlock]` list.
        // The convenience constructor wraps a single AttributedString
        // into one `.paragraph` block; we extract it back out for
        // the round-trip assertion.
        guard case let .text(_, body)? = store.notes.first?.content else {
            Issue.record("Expected stored content to be .text")
            return
        }
        guard let firstBlock = body.first,
              case let .paragraph(recovered) = firstBlock.kind else {
            Issue.record("Expected body to start with a paragraph block carrying the message")
            return
        }
        #expect(recovered == attributed,
                "Per-run AttributedString attributes must survive the store add/read round-trip")
    }
}
