import Foundation

/// A kind of note that counts toward a goal by itself. The raw values are
/// stored on the server; add new ones, don't rename.
///
/// Workouts from Apple Health come in as Activity notes.
enum GoalSource: String, Codable, CaseIterable, Identifiable {
    case any, run, walk, strength, workout, activity, meal, recipe, book, sleep, mood, media, pets

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any:      "Any note"
        case .run:      "Runs"
        case .walk:     "Walks and hikes"
        case .strength: "Strength workouts"
        case .workout:  "Any workout"
        case .activity: "Activity notes"
        case .meal:     "Meals"
        case .recipe:   "Recipes"
        case .book:     "Book notes"
        case .sleep:    "Sleep notes"
        case .mood:     "Mood notes"
        case .media:    "Photos and videos"
        case .pets:     "Pet notes"
        }
    }

    /// What the note is, for a goal that starts one.
    var noteType: NoteType {
        switch self {
        case .any, .media:              .general
        case .run, .strength, .workout: .workout
        case .walk, .activity:          .activity
        case .meal:   .meal
        case .recipe: .recipe
        case .book:   .book
        case .sleep:  .sleep
        case .mood:   .mood
        case .pets:   .pets
        }
    }

    func matches(_ note: MockNote) -> Bool {
        switch self {
        case .any:      !note.isChallengeCard
        case .run:      Self.isExercise(note) && Self.mentions(Self.runWords, in: note)
            && !note.timelineTitle.lowercased().contains("errand")
        case .walk:     Self.isExercise(note) && Self.mentions(Self.walkWords, in: note)
        case .strength: Self.isStrength(note)
        case .workout:  note.type == .workout || (note.type == .activity && note.healthImportUUID != nil)
        case .activity: note.type == .activity
        case .meal:     note.type == .meal
        case .recipe:   note.type == .recipe
        case .book:     note.type == .book
        case .sleep:    note.type == .sleep
        case .mood:     note.type == .mood
        case .media:    note.mediaPayload != nil || note.textBodyBlocks.contains(where: \.isMedia)
        case .pets:     note.type == .pets
        }
    }

    private static let runWords: Set<String> = ["run", "running", "ran", "jog", "jogging", "treadmill"]
    private static let walkWords: Set<String> = ["walk", "walking", "walked", "hike", "hiking", "hiked"]

    /// How far a run or walk was, 0 when that wasn't recorded, `nil` when the
    /// note isn't one. A watch's distance goes before a typed one, since a
    /// matched note has both.
    static func distances(_ note: MockNote) -> [GoalSource: Double] {
        var result: [GoalSource: Double] = [:]
        for (source, words) in [(GoalSource.run, runWords), (.walk, walkWords)] where source.matches(note) {
            // Ten minutes on the treadmill between lifts: only that counts,
            // not everything the watch measured.
            let parts = note.workoutEntries.filter { !words.isDisjoint(with: self.words($0.name)) }
            // The same for a run and a walk in one note, each with its own.
            let others = source == .run ? walkWords : runWords
            let hasOther = note.workoutEntries.contains { entry in
                let name = self.words(entry.name)
                return entry.totalDistanceMeters > 0 && words.isDisjoint(with: name) && !others.isDisjoint(with: name)
            }
            let isPart = !parts.isEmpty && (hasOther || words.isDisjoint(with: self.words(note.workoutActivity ?? note.timelineTitle)))
            let typed = (isPart ? parts : note.workoutEntries).reduce(0) { $0 + $1.totalDistanceMeters }
            result[source] = isPart ? typed : note.details?.health?.distanceMeters ?? typed
        }
        return result
    }

    private static func isExercise(_ note: MockNote) -> Bool {
        note.type == .workout || note.type == .activity
    }

    /// What it was comes from the picked activity, or from the title when
    /// there isn't one. "Walking lunges" in a gym log isn't a walk.
    private static func mentions(_ words: Set<String>, in note: MockNote) -> Bool {
        if note.workoutActivity == nil, !note.workoutEntries.isEmpty, note.type == .workout,
           !words.isDisjoint(with: self.words(note.workoutEntries.map(\.name).joined(separator: " "))) {
            return note.workoutEntries.contains { entry in
                !words.isDisjoint(with: self.words(entry.name))
                    && entry.sets.contains { $0.distanceMeters != nil || $0.durationSeconds != nil }
            }
        }
        return !words.isDisjoint(with: self.words(note.workoutActivity ?? note.timelineTitle))
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter }.map(String.init))
    }

    private static func isStrength(_ note: MockNote) -> Bool {
        guard isExercise(note) else { return false }
        let named = words(note.workoutActivity ?? note.timelineTitle)
        if !named.isDisjoint(with: ["strength", "functional", "weights", "lifting", "core"]) { return true }
        return note.type == .workout && note.workoutEntries.contains { entry in
            entry.sets.contains { $0.reps != nil || $0.weightKg != nil }
        }
    }
}

extension Goal {
    func counts(_ note: MockNote) -> Bool { counts.contains { $0.matches(note) } }

    /// The kind of note "Write about it" opens.
    var noteType: NoteType {
        GoalSource.allCases.first(where: counts.contains)?.noteType ?? .general
    }
}
