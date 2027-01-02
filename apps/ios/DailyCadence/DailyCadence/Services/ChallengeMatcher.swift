import Foundation

extension ChallengeDay {
    /// A higher target tomorrow shouldn't disqualify today's workout.
    func matchingTasks(for challenge: Challenge) -> [ChallengeTask] {
        challenge.tasks(on: day).map { task in
            var task = task
            if let entry = entries[task.id], entry.isDone { task.amount = entry.target ?? task.amount }
            return task
        }
    }
}

/// What can count without asking, including workouts brought in from Health.
enum ChallengeMatcher {
    /// Keep just the facts needed to replace a match or show a book offline.
    /// An empty set also records that a note no longer counts on this day.
    struct Note: Codable, Hashable {
        let id: UUID
        let at: Date?
        var changedAt: Date
        private var kindNames: Set<String>
        var kinds: Set<ChallengeTask.Kind> {
            get { Set(kindNames.compactMap(ChallengeTask.Kind.init(rawValue:))) }
            set { kindNames = Set(newValue.map(\.rawValue)) }
        }
        var hasUnknownKind: Bool { kinds.count != kindNames.count }
        var minutes: Double?
        var meters: Double?
        private var reading: Reading?
        var book: LookBackNote? {
            get { reading?.note }
            set { reading = newValue.map(Reading.init) }
        }

        /// Keep the original book status even if Progress doesn't know it yet.
        private struct Reading: Codable, Hashable {
            struct Details: Codable, Hashable {
                let author: String?
                let pagesRead: Int?
                let bookStatus: String?
                let cover: BookCover?
                let pageCount: Int?
            }

            let occurredAt: Date
            let type: String
            let title: String
            let details: Details?

            init(_ note: LookBackNote) {
                (occurredAt, type, title) = (note.occurredAt, note.type.rawValue, note.title)
                details = note.details.map {
                    Details(author: $0.author, pagesRead: $0.pagesRead, bookStatus: $0.bookStatus?.rawValue,
                            cover: $0.cover, pageCount: $0.pageCount)
                }
            }

            var note: LookBackNote {
                LookBackNote(occurredAt: occurredAt, type: NoteType(rawValue: type) ?? .book, title: title,
                             details: details.map {
                    NoteDetails(author: $0.author, pagesRead: $0.pagesRead,
                                bookStatus: $0.bookStatus.flatMap(NoteDetails.BookStatus.init(rawValue:)),
                                cover: $0.cover, pageCount: $0.pageCount)
                })
            }
        }

        private enum CodingKeys: String, CodingKey {
            case id, at, changedAt, kindNames = "kinds", minutes, meters, reading = "book"
        }

        init(id: UUID, at: Date?, changedAt: Date, kinds: Set<ChallengeTask.Kind> = [],
             minutes: Double? = nil, meters: Double? = nil, book: LookBackNote? = nil) {
            (self.id, self.at, self.changedAt) = (id, at, changedAt)
            kindNames = Set(kinds.map(\.rawValue))
            (self.minutes, self.meters, reading) = (minutes, meters, book.map(Reading.init))
        }

        func removed(at time: Date) -> Note { Note(id: id, at: at, changedAt: time) }

        func matches(_ task: ChallengeTask) -> Bool {
            guard task.canMatchNote, kindNames.contains(task.kind.rawValue) else { return false }
            guard let minutes, let amount = task.amount else { return true }
            switch task.unit {
            case .minutes, nil: return minutes >= amount
            case .hours: return minutes >= amount * 60
            default: return true
            }
        }
    }

    static func facts(_ note: MockNote, now: Date) -> Note {
        var result = Note(id: note.id, at: note.occurredAt, changedAt: now)
        guard !note.isChallengeCard, let at = note.occurredAt, note.cancelledAt == nil,
              at <= now.addingTimeInterval(60) || (note.completedAt != nil && CalendarDay(at) <= CalendarDay(now))
        else { return result }

        switch note.type {
        case .book:
            result.kinds.insert(.read)
            let details = note.details
            result.book = LookBackNote(
                occurredAt: at, type: .book, title: note.cardTitle.trimmingCharacters(in: .whitespacesAndNewlines),
                details: NoteDetails(author: details?.author, pagesRead: details?.pagesRead, bookStatus: details?.bookStatus,
                                     cover: details?.cover, pageCount: details?.pageCount)
            )
        case .general:
            // A media card's default title ("Photo") isn't writing.
            let words = note.mediaPayload.map { $0.caption ?? "" } ?? [note.cardTitle, note.timelineMessage ?? ""].joined(separator: " ")
            if words.contains(where: \.isLetter) { result.kinds.insert(.journal) }
        case .workout, .activity:
            if GoalSource.workout.matches(note) { result.kinds.insert(.workout) }
            let walk = GoalSource.walk.matches(note)
            if walk { result.kinds.insert(.walk) }
            let name = note.workoutActivity ?? note.timelineTitle
            let words = Set(name.lowercased().split { !$0.isLetter }.map(String.init))
            let indoor = !words.isDisjoint(with: ["indoor", "indoors", "treadmill", "stationary", "spin"])
                || note.workoutEntries.contains { $0.name.localizedCaseInsensitiveContains("treadmill") }
            let outside = !words.isDisjoint(with: ["outdoors", "outdoor", "outside", "trail", "skiing", "snowboarding", "surfing", "kayaking"])
            if !indoor && (walk || GoalSource.run.matches(note) || outside) { result.kinds.insert(.outdoorWorkout) }
            let health = note.details?.health
            let seconds = note.workoutEntries.reduce(0) { $0 + $1.totalDurationSeconds }
            if let duration = note.workoutDurationSeconds { result.minutes = Double(duration) / 60 }
            else if let minutes = health?.minutes { result.minutes = Double(minutes) }
            else if seconds > 0 { result.minutes = Double(seconds) / 60 }
            let meters = health?.distanceMeters ?? note.workoutEntries.reduce(0) { $0 + $1.totalDistanceMeters }
            if meters > 0 { result.meters = meters }
        default: break
        }
        return result
    }

    /// Reassign after an edit, deletion or merge. A walk can fill a workout
    /// slot, but a gym workout can't take the place of a walk.
    static func count(in day: inout ChallengeDay, for challenge: Challenge, at time: Date) {
        guard let notes = day.notes else { return }
        let tasks = day.matchingTasks(for: challenge)
        let ignored = day.ignoredNotes ?? []
        let attached = Set(tasks.compactMap { day.entries[$0.id]?.noteId })
        var candidates = notes.values.filter { !$0.kinds.isEmpty && !ignored.contains($0.id) }
            .sorted { ($0.at ?? .distantPast, $0.id.uuidString) < ($1.at ?? .distantPast, $1.id.uuidString) }
        func priority(_ kind: ChallengeTask.Kind) -> Int {
            switch kind {
            case .walk: 0
            case .outdoorWorkout: 1
            default: 2
            }
        }
        func minutes(_ task: ChallengeTask) -> Double {
            (task.amount ?? 0) * (task.unit == .hours ? 60 : 1)
        }
        let ordered = tasks.sorted { lhs, rhs in
            // Attach spare notes to hand checks last. The check stays if its note goes.
            let left = day.entries[lhs.id]?.byHand == true, right = day.entries[rhs.id]?.byHand == true
            if left != right { return right }
            if priority(lhs.kind) != priority(rhs.kind) { return priority(lhs.kind) < priority(rhs.kind) }
            return minutes(lhs) > minutes(rhs)
        }
        for task in ordered where task.kind != .photo && task.canMatchNote {
            let old = day.entries[task.id]
            let byHand = old?.byHand == true
            // An unchecked task can't take its replacement from another check.
            let unchecked = old?.isDone == false && day.ignoredNotes != nil
            func matches(_ note: Note) -> Bool {
                note.matches(task) && !(unchecked && attached.contains(note.id))
            }
            let match = task.kind == .read
                ? candidates.lastIndex(where: matches)
                : candidates.firstIndex(where: matches)
            guard let index = match else {
                if let id = old?.noteId, notes[id]?.hasUnknownKind == false {
                    day.entries[task.id] = .init(isDone: byHand, byHand: byHand, target: byHand ? task.amount : nil, changedAt: time)
                }
                continue
            }
            let note = candidates.remove(at: index)
            var amount: Double?
            if task.kind == .read {
                // The store computes pages from successive notes for this book.
                amount = old?.noteId == note.id ? old?.amount : nil
            } else if task.unit == .hours {
                amount = note.minutes.map { $0 / 60 }
            } else if task.unit == .minutes || task.unit == nil {
                amount = note.minutes
            }
            var entry = ChallengeDay.Entry(isDone: true, noteId: note.id, byHand: byHand, amount: amount, target: task.amount,
                                           meters: note.meters, book: note.book?.title, changedAt: old?.changedAt ?? time)
            if entry != old {
                entry.changedAt = time
                day.entries[task.id] = entry
            }
        }
    }
}
