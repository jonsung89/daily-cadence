import Foundation

/// A ready-made challenge people can join. Adding one here puts it in the list.
struct ChallengePreset: Identifiable, Hashable {
    /// One version of it, like Hard or Soft.
    struct Level: Identifiable, Hashable {
        let id: String
        /// On the switch between versions.
        let title: String
        /// What the challenge is called once joined.
        let name: String
        let tasks: [ChallengeTask]
        let missRule: Challenge.MissRule
    }

    enum Category: String, CaseIterable, Identifiable {
        case fitness, mind, money, food
        var id: String { rawValue }
        var title: String { rawValue.capitalized }
    }

    /// Who made it and what to know first. Only for challenges that have that.
    struct About: Hashable {
        let createdBy: String
        let daysOff: String
        let health: String
        let trademark: String
    }

    let id: String
    let name: String
    let about: String
    let length: Int
    let categories: [Category]
    let color: ChallengeColor
    let levels: [Level]
    var details: About?

    static func find(_ id: String?) -> ChallengePreset? { all.first { $0.id == id } }

    /// Matches the name, what it's about, and its tasks.
    func matches(_ search: String) -> Bool {
        let words = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return true }
        return ([name, about] + levels.flatMap { [$0.name] + $0.tasks.map(\.name) }).contains { $0.localizedStandardContains(words) }
    }

    /// The challenge as it's joined, before the user changes anything.
    func challenge(_ level: Level, startsOn: CalendarDay) -> Challenge {
        // New ids, so two tries at the same one don't share tasks.
        let tasks = level.tasks.map { task in var task = task; task.id = UUID(); return task }
        return Challenge(preset: id, level: level.id, name: level.name, length: length, tasks: tasks, color: color,
                         startsOn: startsOn, reminderMinutes: 20 * 60, dayEndsAt: 2 * 60, missRule: level.missRule)
    }

    private static func task(_ kind: ChallengeTask.Kind, _ name: String, _ amount: Double? = nil, _ unit: ChallengeTask.Unit? = nil, _ detail: String? = nil) -> ChallengeTask {
        ChallengeTask(kind: kind, name: name, amount: amount, unit: unit, detail: detail)
    }

    static let all: [ChallengePreset] = [
        .init(id: "75", name: "75 Hard", about: "Exercise, water, reading and a photo, every day.", length: 75, categories: [.fitness, .mind], color: .pink, levels: [
            .init(id: "hard", title: "Hard", name: "75 Hard", tasks: [
                task(.workout, "Workout", 45, .minutes), task(.outdoorWorkout, "Outdoor workout", 45, .minutes), task(.water, "Water", 1, .gallons),
                task(.read, "Read", 10, .pages), task(.eatWell, "Eat to your plan", nil, nil, "No alcohol"), task(.photo, "Progress photo"),
            ], missRule: .startOver),
            .init(id: "soft", title: "Soft", name: "75 Soft", tasks: [
                task(.workout, "Exercise", 45, .minutes, "1 easy day a week"), task(.water, "Water", 3, .liters),
                task(.read, "Read", 10, .pages), task(.eatWell, "Eat well", nil, nil, "Alcohol only socially"),
            ], missRule: .keepGoing),
            .init(id: "own", title: "My own", name: "My 75", tasks: [
                task(.workout, "Workout", 30, .minutes), task(.water, "Water", 80, .ounces),
                task(.skincare, "Skincare", nil, nil, "Night"), task(.sleep, "In bed by 11"),
            ], missRule: .ask),
        ], details: .init(
            createdBy: "Andy Frisella", daysOff: "None",
            health: "Ask your doctor first if you’re pregnant, injured, have a health condition or have had an eating disorder.",
            trademark: "75 HARD is a trademark of 44Seven Media, LLC. DailyCadence is a separate app."
        )),
        .init(id: "alcohol-free", name: "Alcohol-free month", about: "No alcohol for 30 days.", length: 30, categories: [.food], color: .lilac, levels: [
            .init(id: "usual", title: "", name: "Alcohol-free month", tasks: [task(.noAlcohol, "No alcohol")], missRule: .ask),
        ]),
        .init(id: "no-spend", name: "No spend month", about: "Only buy what you need for 30 days.", length: 30, categories: [.money], color: .clay, levels: [
            .init(id: "usual", title: "", name: "No spend month", tasks: [task(.noSpend, "Only buy what you need")], missRule: .ask),
        ]),
        .init(id: "walk", name: "Walk every day", about: "30 minutes a day for 30 days.", length: 30, categories: [.fitness], color: .forest, levels: [
            .init(id: "usual", title: "", name: "Walk every day", tasks: [task(.walk, "Walk", 30, .minutes)], missRule: .ask),
        ]),
    ]
}
