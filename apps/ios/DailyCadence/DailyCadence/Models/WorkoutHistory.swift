import Foundation

/// What was lifted before, read from the notes already on this device: the
/// numbers to beat in the workout editor, and past workouts to repeat.
///
/// Built from Library's list, so it works without a connection too.
struct WorkoutHistory {
    struct Session: Equatable {
        let date: Date
        let sets: [WorkoutSet]

        /// The heaviest set, or the first one when there are no weights.
        var topSet: WorkoutSet? {
            WorkoutEntry(name: "", sets: sets).topSet ?? sets.first
        }
    }

    /// The most recent session with sets, for each exercise.
    private(set) var lastSessions: [UUID: Session] = [:]
    /// Past workouts and classes, newest first. The same exercises in the same
    /// order count as one workout, so four leg days show up once.
    private(set) var workouts: [MockNote] = []

    /// Classes the user has done, latest first.
    var activities: [String] {
        var seen: Set<String> = []
        return workouts.compactMap(\.workoutActivity).filter { seen.insert($0).inserted }
    }

    init() {}

    /// Only looks at notes before `date`: an old workout opened for editing
    /// is compared with the one before it, not with last week's.
    init(notes: [MockNote], before date: Date, excluding noteId: UUID? = nil) {
        let past = notes
            .filter { note in
                note.id != noteId && (!note.workoutEntries.isEmpty || note.workoutActivity != nil)
                    && (note.occurredAt.map { $0 < date } ?? false)
            }
            .sorted { ($0.occurredAt ?? .distantPast) > ($1.occurredAt ?? .distantPast) }
        var seen: Set<[String]> = []
        for note in past {
            for entry in note.workoutEntries {
                let sets = entry.sets.filter { !$0.isEmpty }
                guard let id = entry.exerciseId, !sets.isEmpty, lastSessions[id] == nil else { continue }
                lastSessions[id] = Session(date: note.occurredAt ?? date, sets: sets)
            }
            if seen.insert([note.workoutActivity ?? ""] + note.workoutEntries.map { Exercise.canonicalName($0.name) }).inserted {
                workouts.append(note)
            }
        }
    }

    func lastSession(of entry: WorkoutEntry) -> Session? {
        entry.exerciseId.flatMap { lastSessions[$0] }
    }
}

extension WorkoutSet {
    /// Same numbers, new identity.
    var copy: WorkoutSet {
        var copy = self
        copy.id = UUID()
        return copy
    }

    /// Only the numbers the editor is showing for this exercise.
    func showing(cardio: Bool) -> WorkoutSet {
        var result = self
        if cardio {
            result.reps = nil
            result.weightKg = nil
        } else {
            result.durationSeconds = nil
            result.distanceMeters = nil
        }
        return result
    }

    /// This set with its blanks filled in from `other`.
    func filled(from other: WorkoutSet) -> WorkoutSet {
        var result = self
        result.reps = reps ?? other.reps
        result.weightKg = weightKg ?? other.weightKg
        result.durationSeconds = durationSeconds ?? other.durationSeconds
        result.distanceMeters = distanceMeters ?? other.distanceMeters
        return result
    }
}
