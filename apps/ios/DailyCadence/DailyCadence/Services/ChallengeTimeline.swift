import CryptoKit
import Foundation

/// Posts finished days as ordinary notes.
struct ChallengeTimeline {
    private let timeline: TimelineStore
    private let challenges: ChallengeStore
    private let now: () -> Date

    init(timeline: TimelineStore, challenges: ChallengeStore, now: @escaping () -> Date = { .now }) {
        self.timeline = timeline
        self.challenges = challenges
        self.now = now
    }

    private static var shared: Self { Self(timeline: .shared, challenges: .shared) }

    static func isPosted(_ challenge: Challenge, on day: CalendarDay) -> Bool { shared.isPosted(challenge, on: day) }
    static func post(_ challenge: Challenge, on day: CalendarDay) { shared.post(challenge, on: day) }
    static func remove(_ challenge: Challenge, on day: CalendarDay) { shared.remove(challenge, on: day) }

    func isPosted(_ challenge: Challenge, on day: CalendarDay) -> Bool {
        note(challenge.id, on: day) != nil
    }

    /// Adds the card once. Does nothing when it's already there.
    func post(_ challenge: Challenge, on day: CalendarDay) {
        let challenge = challenges.challenge(challenge.id) ?? challenge
        let timestamp = now()
        let today = CalendarDay(timestamp)
        guard challenge.showsOnTimeline, day <= today, !isPosted(challenge, on: day) else { return }

        let progress = challenges.day(challenge.id, on: day)
        guard progress.isComplete(for: challenge), let dayNumber = number(of: day, in: challenge) else { return }

        let card = NoteDetails.ChallengeCard(
            challengeId: challenge.id, name: challenge.name, dayNumber: dayNumber, day: day,
            tasksDone: progress.doneCount(of: challenge), total: challenge.tasks(on: day).count,
            color: challenge.color, mark: progress.mark
        )
        let evening = CalendarDay.gregorian.date(bySettingHour: 20, minute: 0, second: 0, of: day.date())
        let occurredAt = day == today ? timestamp : min(evening ?? day.date(), timestamp)
        // `restore`, not `add`: a card taken off before has the same id, and
        // `add` would leave it deleted.
        timeline.restore(MockNote(
            id: Self.noteId(challenge.id, on: day), occurredAt: occurredAt,
            type: .general, content: .text(title: card.title), details: NoteDetails(challenge: card)
        ), keepingServerCopy: true)
    }

    func remove(_ challenge: Challenge, on day: CalendarDay) {
        guard let note = note(challenge.id, on: day) else { return }
        timeline.delete(noteId: note.id)
    }

    private func note(_ challengeId: UUID, on day: CalendarDay) -> MockNote? {
        let id = Self.noteId(challengeId, on: day)
        if let note = timeline.findLoadedNote(by: id) { return note.isChallengeCard ? note : nil }
        // A note added to an unloaded day may only be in the outbox.
        return timeline.withLocalChanges([], fetchedAt: .distantPast)
            .first { $0.id == id && $0.isChallengeCard }
    }

    private func number(of day: CalendarDay, in challenge: Challenge) -> Int? {
        if challenge.contains(day) { return challenge.number(of: day) }
        guard let attempt = challenge.earlierTries.last(where: { $0.start <= day && day <= $0.end }) else { return nil }
        return (CalendarDay.gregorian.dateComponents([.day], from: attempt.start.date(), to: day.date()).day ?? 0) + 1
    }

    /// The same challenge and day have the same note id on every iPhone.
    static func noteId(_ challengeId: UUID, on day: CalendarDay) -> UUID {
        let key = "challenge-day:\(challengeId.uuidString.lowercased()):\(day.string)"
        var bytes = Array(SHA256.hash(data: Data(key.utf8)).prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x80
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return UUID(uuid: (bytes[0], bytes[1], bytes[2], bytes[3], bytes[4], bytes[5], bytes[6], bytes[7],
                           bytes[8], bytes[9], bytes[10], bytes[11], bytes[12], bytes[13], bytes[14], bytes[15]))
    }
}

extension NoteDetails.ChallengeCard {
    /// The same card with the day's latest mark and count.
    func current(in store: ChallengeStore) -> Self {
        guard let challenge = store.challenge(challengeId) else { return self }
        let progress = store.day(challengeId, on: day)
        var card = self
        card.mark = progress.mark
        card.tasksDone = progress.doneCount(of: challenge)
        card.total = challenge.tasks(on: day).count
        return card
    }
}
