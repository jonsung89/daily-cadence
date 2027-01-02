import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct ChallengeMatcherTests {
    private let today = CalendarDay("2027-02-10")!
    private var now: Date { today.date().addingTimeInterval(14 * 3600) }

    private func exercise(_ activity: String, minutes: Int? = nil) -> MockNote {
        MockNote(occurredAt: now, type: .workout, content: .text(title: activity),
                 workoutDurationSeconds: minutes.map { $0 * 60 }, workoutActivity: activity)
    }

    @Test func oneNoteOneTaskAndOutdoorGetsFirstChoice() {
        let hard = ChallengePreset.all[0]
        let challenge = hard.challenge(hard.levels[0], startsOn: today)
        let workout = challenge.tasks[0].id, outside = challenge.tasks[1].id
        let store = ChallengeStore(now: { now })
        store.save(challenge)
        func day() -> ChallengeDay { store.day(challenge.id, on: today) }
        store.noteSaved(exercise("Running", minutes: 44))
        #expect(day().entries.isEmpty)
        var run = exercise("Running", minutes: 45)
        run.details = NoteDetails(health: HealthSummary(sessionId: "run", source: "Watch", distanceMeters: 3200))
        store.noteSaved(run)
        store.noteSaved(run)
        #expect(day().entries[outside]?.noteId == run.id && !day().isDone(workout))
        #expect(day().entries[outside]?.meters == 3200 && day().entries[outside]?.amount == 45)
        let classNote = exercise("Indoor cycling")
        store.noteSaved(classNote)
        #expect(day().entries[workout]?.noteId == classNote.id)
        var edited = run
        edited.workoutDurationSeconds = 20 * 60
        store.noteSaved(edited, replacing: run)
        #expect(!day().isDone(outside) && day().isDone(workout))
        store.noteSaved(exercise("Outdoor cycling"))
        #expect(day().isDone(outside))
        store.noteRemoved(classNote)
        let second = exercise("Running")
        store.noteSaved(second)
        #expect(day().isDone(workout) && day().isDone(outside))
        store.setDone(false, task: outside, challenge: challenge.id, on: today)
        store.noteSaved(second, replacing: second)
        #expect(!day().isDone(outside) && day().isDone(workout))
    }

    @Test func movingDeletingAndTurningOffAMatch() {
        let task = ChallengeTask(kind: .walk, name: "Walk")
        let challenge = Challenge(name: "Walk", length: 7, tasks: [task], startsOn: today.adding(-1), dayEndsAt: 120)
        let store = ChallengeStore(now: { now })
        store.save(challenge)
        let yesterday = today.adding(-1)
        func done(_ day: CalendarDay) -> Bool { store.day(challenge.id, on: day).isDone(task.id) }
        var note = exercise("Hiking")
        note.occurredAt = today.date().addingTimeInterval(3600)
        store.noteSaved(note)
        #expect(done(yesterday) && !done(today))
        var moved = note
        moved.occurredAt = now
        store.noteSaved(moved, replacing: note)
        #expect(!done(yesterday) && done(today))
        store.setDone(false, task: task.id, challenge: challenge.id, on: today)
        store.noteSaved(moved, replacing: moved)
        store.noteSaved(note, replacing: moved)
        #expect(!done(today) && !done(yesterday))
        var walk = exercise("Walking")
        walk.details = NoteDetails(health: HealthSummary(sessionId: "walk", source: "Watch", distanceMeters: 5))
        store.noteSaved(walk)
        #expect(done(today))
        #expect(store.totals(challenge).lines.map(\.label) == ["of 7 days"])
        walk.details?.health?.distanceMeters = 3200
        store.noteSaved(walk)
        #expect(store.totals(challenge).lines.first?.label.hasSuffix("outside") == true)
        store.noteRemoved(walk)
        #expect(!done(today))
        store.noteSaved(walk)
        store.setDone(true, task: task.id, challenge: challenge.id, on: today)
        store.noteRemoved(walk)
        #expect(done(today))
    }

    @Test func plansCancellationsAndManualOnlyTasks() {
        var note = exercise("Treadmill run")
        #expect(ChallengeMatcher.facts(note, now: now).kinds == [.workout])
        note.occurredAt = now.addingTimeInterval(1800)
        #expect(ChallengeMatcher.facts(note, now: now).kinds.isEmpty)
        note.completedAt = now
        #expect(ChallengeMatcher.facts(note, now: now).kinds == [.workout])
        note.cancelledAt = now
        #expect(ChallengeMatcher.facts(note, now: now).kinds.isEmpty)
        var journal = MockNote(occurredAt: now, type: .general, content: .text(title: "   "))
        #expect(ChallengeMatcher.facts(journal, now: now).kinds.isEmpty)
        journal.content = .text(title: "I went skiing")
        #expect(ChallengeMatcher.facts(journal, now: now).kinds == [.journal])
        for type in [NoteType.meal, .sleep, .mood] {
            journal.type = type
            #expect(ChallengeMatcher.facts(journal, now: now).kinds.isEmpty)
        }
        let store = ChallengeStore(now: { now })
        let task = ChallengeTask(kind: .workout, name: "Move")
        let challenge = Challenge(name: "One day", length: 1, tasks: [task], startsOn: today)
        store.save(challenge)
        var before = exercise("Yoga")
        before.occurredAt = today.adding(-1).date()
        store.noteSaved(before)
        store.leave(challenge.id)
        store.noteSaved(exercise("Yoga"))
        #expect(store.allDays(challenge.id).isEmpty)
    }

    @Test func bookPaceAndPagesSurviveReopeningWithoutTheTimeline() throws {
        let files = ChallengeFiles(root: nil), user = UUID()
        let store = ChallengeStore(files: files, now: { now })
        store.open(for: user)
        let challenge = Challenge(name: "Read", length: 30, tasks: [
            .init(kind: .read, name: "Read", amount: 10, unit: .pages)
        ], startsOn: today.adding(-10))
        store.save(challenge)
        func book(_ day: CalendarDay, page: Int) -> MockNote {
            MockNote(occurredAt: day.date(), type: .book, content: .text(title: "Dune"), details: NoteDetails(pagesRead: page))
        }
        var first = book(today.adding(-5), page: 50)
        first.details?.cover = BookCover(id: 12)
        first.details?.pageCount = 200
        store.noteSaved(first)
        #expect(store.book(challenge)?.daysLeft == nil)
        store.noteSaved(book(today, page: 100))
        let next = ChallengeStore(files: files, now: { now })
        next.open(for: user)
        let reading = try #require(next.book(challenge))
        #expect(reading.page == 100 && reading.cover?.id == 12 && reading.pageCount == 200)
        #expect(reading.daysLeft == 10)
        // Day one counts the target. Only the second note tells us a difference.
        #expect(next.totals(challenge).lines.map(\.value) == ["60", "1", "2"])
        let task = challenge.tasks[0].id
        #expect(next.day(challenge.id, on: today.adding(-5)).entries[task]?.amount == nil)
        #expect(next.day(challenge.id, on: today).entries[task]?.amount == 50)
        var corrected = first
        corrected.details?.pagesRead = 60
        next.noteSaved(corrected, replacing: first)
        #expect(next.day(challenge.id, on: today).entries[task]?.amount == 40)
        var finished = book(today, page: 200)
        finished.occurredAt = now
        next.noteSaved(finished)
        #expect(next.book(challenge)?.daysLeft == nil)

        let prior = LookBackNote(occurredAt: challenge.startsOn.adding(-1).date(), type: .book,
                                 title: "Dune", details: NoteDetails(pagesRead: 43))
        let withHistory = ChallengeStore(bookHistory: { [prior] }, now: { now })
        withHistory.save(challenge)
        withHistory.noteSaved(first)
        #expect(withHistory.day(challenge.id, on: today.adding(-5)).entries[task]?.amount == 7)
    }
}
