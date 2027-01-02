import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct ChallengeTimelineTests {
    @Test func postsOneOrdinaryNoteOnAnUnloadedDay() async throws {
        let server = StubServer()
        let storage = StubStorage()
        let repository = NotesRepository(client: server.client, mediaStorage: storage, backgroundStorage: storage)
        let userId = UUID()
        let timeline = TimelineStore(
            initialNotes: [], repository: repository, outbox: NoteOutbox(root: nil),
            library: LibraryStore(repository: repository, root: nil)
        ) { userId }
        let yesterday = CalendarDay.today.adding(-1)
        let preset = ChallengePreset.all[0]
        let challenge = preset.challenge(preset.levels[0], startsOn: yesterday.adding(-12))
        let challenges = ChallengeStore()
        challenges.save(challenge)
        let cards = ChallengeTimeline(timeline: timeline, challenges: challenges)

        cards.post(challenge, on: yesterday)
        #expect(!cards.isPosted(challenge, on: yesterday))
        challenges.markAllDone(challenge: challenge.id, on: yesterday)
        cards.post(challenge, on: yesterday)
        #expect(cards.isPosted(challenge, on: yesterday))
        cards.post(challenge, on: yesterday)
        try await server.settle(timeline)

        let id = ChallengeTimeline.noteId(challenge.id, on: yesterday)
        let note = try #require(try await repository.fetchNote(id: id))
        let details = try #require(note.details?.challenge)
        let occurredAt = try #require(note.occurredAt)
        #expect(server.requests.filter { $0.isNoteWrite && $0.method == "POST" }.count == 1)
        #expect(note.type == .general)
        #expect(note.timelineTitle == "75 Hard, day 13")
        #expect(note.textBodyBlocks.isEmpty)
        #expect(details.challengeId == challenge.id)
        #expect(details.day == yesterday)
        #expect(details.summary == "All 6 done")
        #expect(details.color == .pink && details.mark == .check)
        #expect(CalendarDay(occurredAt) == yesterday)
        #expect(CalendarDay.gregorian.component(.hour, from: occurredAt) == 20)
        #expect(!GoalSource.any.matches(note))

        await timeline.prefetch(userId: userId, day: yesterday.date())
        #expect(cards.isPosted(challenge, on: yesterday))
        challenges.setMark(.heart, challenge: challenge.id, on: yesterday)
        let task = challenge.tasks[0].id
        challenges.setDone(false, task: task, challenge: challenge.id, on: yesterday)
        // The card follows the challenge, and the note itself isn't rewritten.
        let shown = details.current(in: challenges)
        #expect(shown.mark == .heart && shown.summary == "5 of 6 done")
        #expect(timeline.findLoadedNote(by: id)?.details?.challenge?.mark == .check)
        #expect(details.current(in: ChallengeStore()) == details)
        challenges.setDone(true, task: task, challenge: challenge.id, on: yesterday)

        cards.remove(challenge, on: yesterday)
        #expect(!cards.isPosted(challenge, on: yesterday))
        try await server.settle(timeline)
        #expect(server.row(id)?["deleted_at"] is String)

        // Added again after being taken off: the same row comes back.
        cards.post(challenge, on: yesterday)
        #expect(cards.isPosted(challenge, on: yesterday))
        try await server.settle(timeline)
        #expect(try await repository.fetchNote(id: id) != nil)
    }

    @Test func usesNowForTodayAndRefusesFutureDays() throws {
        let timeline = TimelineStore(initialNotes: [], outbox: NoteOutbox(root: nil), library: LibraryStore(root: nil)) { nil }
        let now = Date.now
        let today = CalendarDay(now)
        let tomorrow = today.adding(1)
        let challenge = Challenge(name: "Read each day", length: 365,
                                  tasks: [ChallengeTask(kind: .read, name: "Read")], startsOn: today)
        let challenges = ChallengeStore()
        challenges.save(challenge)
        challenges.markAllDone(challenge: challenge.id, on: today)
        challenges.markAllDone(challenge: challenge.id, on: tomorrow)
        let cards = ChallengeTimeline(timeline: timeline, challenges: challenges, now: { now })

        cards.post(challenge, on: today)
        cards.post(challenge, on: tomorrow)

        let id = ChallengeTimeline.noteId(challenge.id, on: today)
        let todayNote = try #require(timeline.notes.first { $0.id == id })
        #expect(todayNote.occurredAt == now)
        #expect(!cards.isPosted(challenge, on: tomorrow))
    }
}
