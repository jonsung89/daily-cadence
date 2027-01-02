import Foundation

/// What was done on one day of a challenge.
struct ChallengeDay: Hashable, Codable, Identifiable {
    let challengeId: UUID
    let day: CalendarDay
    /// Keep other matches too, in case the note that counted is removed.
    var notes: [UUID: ChallengeMatcher.Note]?
    var ignoredNotes: Set<UUID>?
    /// By task id.
    var entries: [UUID: Entry] = [:]
    /// Progress photos and short videos. Only shown to the user.
    var photos: [Photo] = []
    /// Photos taken off, so another iPhone's copy can't bring them back.
    var removedPhotos: Set<UUID> = []
    /// What's drawn on the day's sticky note.
    private var markName = Mark.check.rawValue
    var mark: Mark {
        get { Mark(rawValue: markName) ?? .check }
        set { if newValue != mark { markName = newValue.rawValue } }
    }
    var markChangedAt: Date = .distantPast

    var id: String { "\(challengeId.uuidString)-\(day.string)" }

    struct Entry: Hashable, Codable {
        var isDone: Bool
        /// The note it was counted from.
        var noteId: UUID?
        /// Checked off by the user, so it stays when the note goes.
        var byHand: Bool
        /// How much was really done, when the note says. In the task's own unit.
        var amount: Double?
        /// The amount asked for when this was checked.
        var target: Double?
        /// For exercise, when the note says.
        var meters: Double?
        /// For reading.
        var book: String?
        var changedAt: Date
    }

    struct Photo: Hashable, Codable, Identifiable {
        var id = UUID()
        /// In the `note-media` bucket. `nil` until it has been sent.
        var full: MediaRef?
        var thumbnail: MediaRef?
        /// `nil` for a photo.
        var videoSeconds: Double?
        /// Width over height.
        var aspect: Double
        var addedAt: Date = .now
    }

    enum Mark: String, Codable, CaseIterable, Identifiable {
        case check, cross, star, smile, heart
        var id: String { rawValue }
        var title: String {
            switch self {
            case .check: "Check"
            case .cross: "Cross it out"
            case .star:  "Star"
            case .smile: "Smile"
            case .heart: "Heart"
            }
        }
    }

    init(challengeId: UUID, day: CalendarDay) { (self.challengeId, self.day) = (challengeId, day) }

    private enum CodingKeys: String, CodingKey {
        case challengeId, day, notes, ignoredNotes, entries, photos, removedPhotos, markName = "mark", markChangedAt
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        challengeId = try box.decode(UUID.self, forKey: .challengeId)
        day = try box.decode(CalendarDay.self, forKey: .day)
        notes = try box.decodeIfPresent([UUID: ChallengeMatcher.Note].self, forKey: .notes)
        ignoredNotes = try box.decodeIfPresent(Set<UUID>.self, forKey: .ignoredNotes)
        entries = try box.decodeIfPresent([UUID: Entry].self, forKey: .entries) ?? [:]
        photos = try box.decodeIfPresent([Photo].self, forKey: .photos) ?? []
        removedPhotos = try box.decodeIfPresent(Set<UUID>.self, forKey: .removedPhotos) ?? []
        markName = try box.decodeIfPresent(String.self, forKey: .markName) ?? Mark.check.rawValue
        markChangedAt = try box.decodeIfPresent(Date.self, forKey: .markChangedAt) ?? .distantPast
    }

    func isDone(_ taskId: UUID) -> Bool { entries[taskId]?.isDone ?? false }

    func doneCount(of challenge: Challenge) -> Int { challenge.tasks(on: day).count { isDone($0.id) } }

    /// Every task done.
    func isComplete(for challenge: Challenge) -> Bool {
        let list = challenge.tasks(on: day)
        return !list.isEmpty && list.allSatisfy { isDone($0.id) }
    }

    /// Joins this with a copy from another iPhone. The latest change to each part wins.
    func joined(with other: ChallengeDay) -> ChallengeDay {
        var result = self
        if let notes = other.notes {
            result.notes = (result.notes ?? [:]).merging(notes) { $0.changedAt >= $1.changedAt ? $0 : $1 }
        }
        if let ignored = other.ignoredNotes { result.ignoredNotes = (result.ignoredNotes ?? []).union(ignored) }
        for (task, entry) in other.entries where (result.entries[task]?.changedAt ?? .distantPast) < entry.changedAt { result.entries[task] = entry }
        result.removedPhotos.formUnion(other.removedPhotos)
        for photo in other.photos {
            if let index = result.photos.firstIndex(where: { $0.id == photo.id }) {
                // One that has been sent knows where it is.
                if result.photos[index].full == nil { result.photos[index].full = photo.full }
                if result.photos[index].thumbnail == nil { result.photos[index].thumbnail = photo.thumbnail }
            } else {
                result.photos.append(photo)
            }
        }
        result.photos.removeAll { result.removedPhotos.contains($0.id) }
        result.photos.sort { ($0.addedAt, $0.id.uuidString) < ($1.addedAt, $1.id.uuidString) }
        if other.markChangedAt >= markChangedAt {
            (result.markName, result.markChangedAt) = (other.markName, other.markChangedAt)
        }
        return result
    }
}

/// How far along a challenge is.
struct ChallengeProgress: Hashable {
    /// Today's number, kept between 1 and the length.
    var dayNumber: Int
    /// Days with every task done, in this try.
    var daysDone: Int
    /// Full days in a row, up to today or yesterday.
    var streak: Int
    /// The longest run in this try.
    var best: Int
    /// Days left, counting today until it's done.
    var daysToGo: Int
    var length: Int
    var lastDay: CalendarDay

    /// Only worth showing once a day was missed. Before that it's the streak again.
    var bestToShow: Int? { best > streak ? best : nil }

    init(_ challenge: Challenge, today: CalendarDay, isComplete: (CalendarDay) -> Bool) {
        length = max(1, challenge.length)
        lastDay = challenge.endsOn
        let number = challenge.number(of: today)
        dayNumber = min(max(number, 1), length)
        var done = 0, run = 0, longest = 0
        for n in stride(from: 1, through: min(number, length), by: 1) {
            if isComplete(challenge.day(numbered: n)) {
                done += 1
                run += 1
                longest = max(longest, run)
            } else if n != number {
                // Today isn't missed until it's over.
                run = 0
            }
        }
        (daysDone, streak, best) = (done, run, longest)
        let isTodayDone = challenge.contains(today) && isComplete(today)
        daysToGo = number < 1 ? length : max(0, length - number + (isTodayDone ? 0 : 1))
    }
}

/// What someone did over a whole challenge.
struct ChallengeTotals: Hashable {
    struct Line: Hashable, Identifiable {
        /// "150", "1,204"
        var value: String
        /// "workouts"
        var label: String
        var id: String { label }
    }
    /// Only things that were done, at most six.
    var lines: [Line] = []
}
