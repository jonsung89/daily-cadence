import Foundation

/// A ready-made goal. Broad on purpose: the name, days and everything else
/// can be changed on the next page.
struct GoalPreset: Identifiable, Hashable {
    struct Unit: Hashable {
        let one: String
        let many: String
    }

    let id: String
    let name: String
    let symbol: String
    let color: GoalColor
    let timesPerWeek: Int
    let unit: Unit
    let counts: Set<GoalSource>
    let reminderMinutes: Int
    /// Goes with the reminder: the small version that counts too.
    let nudge: String

    static func find(_ id: String?) -> GoalPreset? { all.first { $0.id == id } }

    /// Shown before "More ideas".
    static let firstShown = 10
    /// For the small sheet on Today.
    static let short = ["run", "read", "sleep", "strong", "cook", "family"].compactMap(find)

    static let all: [GoalPreset] = [
        .init("run", "Run", "figure.run", .clay, 3, ("run", "runs"), [.run], evening, "A slow lap around the block counts."),
        .init("read", "Read more", "book", .dusk, 4, ("day", "days"), [.book], night, "One page counts."),
        .init("sleep", "Sleep better", "moon.zzz", .dusk, 5, ("night", "nights"), [.sleep], night, "Time to start slowing down."),
        .init("strong", "Get stronger", "dumbbell", .clay, 3, ("workout", "workouts"), [.strength], evening, "Ten push-ups at home count."),
        .init("cook", "Cook at home", "frying.pan", .ochre, 3, ("meal", "meals"), [.recipe], afternoon, "Eggs on toast count."),
        .init("walk", "Walk more", "figure.walk", .moss, 5, ("walk", "walks"), [.walk], midday, "Five minutes counts."),
        .init("journal", "Write more", "pencil.line", .plum, 5, ("day", "days"), [.any], night, "One sentence counts."),
        .init("calm", "Feel calmer", "figure.mind.and.body", .sage, 4, ("time", "times"), [], morning, "Three slow breaths count."),
        .init("family", "Stay in touch", "phone", .rose, 2, ("time", "times"), [], evening, "A voice message counts."),
        .init("money", "Save money", "banknote", .moss, 2, ("day", "days"), [], morning, "Writing down what you spent counts."),
        .init("phone", "Less screen time", "iphone.slash", .dusk, 4, ("day", "days"), [], evening, "Ten minutes away from it counts."),
        .init("water", "Drink more water", "waterbottle", .teal, 5, ("day", "days"), [], midday, "One glass now counts."),
        .init("lang", "Learn a language", "character.bubble", .ochre, 4, ("day", "days"), [], evening, "Five words count."),
        .init("music", "Play music", "music.note", .clay, 3, ("time", "times"), [], evening, "One song counts."),
        .init("home", "Tidy my home", "house", .ochre, 3, ("time", "times"), [], evening, "Putting away five things counts."),
        .init("art", "Make something", "paintpalette", .plum, 3, ("time", "times"), [], evening, "A two minute doodle counts."),
    ]

    private static let morning = 7 * 60 + 30, midday = 12 * 60 + 15, afternoon = 16 * 60 + 30
    private static let evening = 17 * 60 + 30, night = 20 * 60 + 30

    private init(
        _ id: String, _ name: String, _ symbol: String, _ color: GoalColor, _ timesPerWeek: Int,
        _ unit: (String, String), _ counts: Set<GoalSource>, _ reminderMinutes: Int, _ nudge: String
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.color = color
        self.timesPerWeek = timesPerWeek
        self.unit = Unit(one: unit.0, many: unit.1)
        self.counts = counts
        self.reminderMinutes = reminderMinutes
        self.nudge = nudge
    }

    func makeGoal(now: Date = .now) -> Goal {
        Goal(preset: id, name: name, symbol: symbol, color: color, timesPerWeek: timesPerWeek,
             counts: counts, reminderMinutes: reminderMinutes, createdAt: now)
    }

    /// A goal the user is writing. The name decides nothing else.
    static func own(named name: String, now: Date = .now) -> Goal {
        Goal(name: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Goal.maxNameLength)),
             reminderMinutes: evening, createdAt: now)
    }

    /// Icons to choose from, the ready-made goals' own first.
    static let symbols: [String] = all.map(\.symbol) + [
        "target", "star", "heart", "leaf", "sun.max", "drop", "figure.yoga", "figure.pool.swim",
        "bicycle", "soccerball", "pawprint", "camera", "gamecontroller", "graduationcap", "briefcase",
        "laptopcomputer", "hammer", "scissors", "cart", "gift", "airplane", "cup.and.saucer",
        "pills", "cross.case", "carrot", "nosign", "person.2", "hands.sparkles",
    ]
}
