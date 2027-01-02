import Foundation

/// A set number of days with the same few tasks every day, like 75 Hard.
///
/// A goal counts once a day. A challenge day is done when all its tasks are.
struct Challenge: Identifiable, Hashable, Codable {
    static let maxNameLength = 60

    let id: UUID
    /// The ready-made challenge it started from, like "75". `nil` when the user wrote it.
    var preset: String?
    /// Which version of it, like "hard".
    var level: String?
    var name: String
    /// How many days.
    var length: Int
    var tasks: [ChallengeTask]
    var removedTasks: [ChallengeTask] = []
    var tasksChangedAt: Date?
    // Show a familiar choice on older phones and save the original string.
    private var colorName: String
    var color: ChallengeColor {
        get { ChallengeColor(rawValue: colorName) ?? .pink }
        set { if newValue != color { colorName = newValue.rawValue } }
    }
    /// Day 1 of this try.
    var startsOn: CalendarDay
    /// Minutes after midnight. `nil` is no reminder.
    var reminderMinutes: Int?
    /// Minutes after midnight when the day changes. Something done at 1 AM
    /// counts for the day before when this is 120.
    var dayEndsAt: Int
    private var ruleName: String
    var missRule: MissRule {
        get { MissRule(rawValue: ruleName) ?? .ask }
        set { if newValue != missRule { ruleName = newValue.rawValue } }
    }
    /// Page reached before this try, by book title.
    var startingPages: [String: Int] = [:]
    /// Tries that ended with "Start again". Their days and photos are kept.
    var earlierTries: [Try] = []
    /// Missed days the user has answered by going on, so they aren't asked twice.
    var keptGoing: Set<CalendarDay> = []
    /// A card on the Timeline for each finished day.
    var showsOnTimeline = true
    /// The vision board across the top of its day page.
    var createdAt: Date
    /// When the user left it before the end.
    var leftAt: Date?
    /// The user has seen the page for finishing it.
    var hasSeenEnd = false
    var deletedAt: Date?
    /// Which copy is newer, when two iPhones changed it.
    var changedAt: Date

    enum MissRule: String, Codable { case startOver, keepGoing, ask }

    struct Try: Codable, Hashable {
        var start: CalendarDay
        /// Its last day, the one that was missed.
        var end: CalendarDay
        /// All the tasks from this try, including ones taken off halfway.
        var tasks: [ChallengeTask]?
    }

    init(
        id: UUID = UUID(), preset: String? = nil, level: String? = nil, name: String, length: Int,
        tasks: [ChallengeTask], color: ChallengeColor = .pink, startsOn: CalendarDay = .today,
        reminderMinutes: Int? = nil, dayEndsAt: Int = 0, missRule: MissRule = .ask, createdAt: Date = .now
    ) {
        (self.id, self.preset, self.level, self.name, self.length) = (id, preset, level, name, length)
        (self.tasks, colorName, self.startsOn) = (tasks, color.rawValue, startsOn)
        (self.reminderMinutes, self.dayEndsAt, ruleName) = (reminderMinutes, dayEndsAt, missRule.rawValue)
        (self.createdAt, changedAt) = (createdAt, createdAt)
    }

    /// The last day, when nothing starts it again.
    var endsOn: CalendarDay { startsOn.adding(max(1, length) - 1) }

    /// The day `date` belongs to, by when this challenge's day ends.
    func day(at date: Date) -> CalendarDay { day(at: date, calendar: CalendarDay.gregorian) }

    /// Use the clock on the wall. The hour before 2 AM can happen twice.
    func day(at date: Date, calendar: Calendar) -> CalendarDay {
        let day = CalendarDay(date, calendar: calendar)
        guard dayEndsAt > 0, let boundary = calendar.date(
            bySettingHour: dayEndsAt / 60, minute: dayEndsAt % 60, second: 0, of: date
        ) else { return day }
        return date < boundary ? day.adding(-1, calendar: calendar) : day
    }

    /// 1 on the first day. 0 or less before it starts, more than `length` after it ends.
    func number(of day: CalendarDay) -> Int {
        let from = startsOn.date(), to = day.date()
        return (CalendarDay.gregorian.dateComponents([.day], from: from, to: to).day ?? 0) + 1
    }

    /// The day with this number.
    func day(numbered number: Int) -> CalendarDay { startsOn.adding(number - 1) }

    func contains(_ day: CalendarDay) -> Bool { day >= startsOn && day <= endsOn }

    /// A task can come back after a gap. Each stretch has its own dates.
    func tasks(on day: CalendarDay) -> [ChallengeTask] {
        let past = earlierTries.first { $0.start <= day && day <= $0.end }
        let list = past?.tasks ?? (tasks + removedTasks)
        return list.filter { ($0.addedOn ?? day) <= day && ($0.removedOn.map { day < $0 } ?? true) }
    }

    /// The editor supplies the current list. Keep the dates we already know.
    mutating func dateTasks(from previous: Challenge, on day: CalendarDay) {
        let started = day >= previous.startsOn
        removedTasks = started ? previous.removedTasks : []
        for index in tasks.indices {
            let id = tasks[index].id
            tasks[index].removedOn = nil
            if let old = previous.tasks.first(where: { $0.id == id }) {
                tasks[index].addedOn = started ? old.addedOn : nil
            } else if let undo = removedTasks.lastIndex(where: { $0.id == id && $0.removedOn == day }) {
                tasks[index] = removedTasks.remove(at: undo)
                tasks[index].removedOn = nil
            } else {
                tasks[index].addedOn = started ? day : nil
            }
        }
        if started {
            for var old in previous.tasks where !tasks.contains(where: { $0.id == old.id }) {
                old.removedOn = day
                removedTasks.append(old)
            }
        }
        tasksChangedAt = tasks == previous.tasks ? previous.tasksChangedAt : changedAt
    }

    enum Status: Hashable { case upcoming, active, finished, left }

    func status(today: CalendarDay) -> Status {
        if leftAt != nil { return .left }
        if today < startsOn { return .upcoming }
        return today > endsOn ? .finished : .active
    }

    // MARK: Reading older or newer versions

    private enum CodingKeys: String, CodingKey {
        case id, preset, level, name, length, tasks, startsOn, reminderMinutes, dayEndsAt, earlierTries, keptGoing
        case colorName = "color", ruleName = "missRule", startingPages
        case removedTasks, tasksChangedAt
        case showsOnTimeline, createdAt, leftAt, hasSeenEnd, deletedAt, changedAt
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        preset = try? box.decodeIfPresent(String.self, forKey: .preset)
        level = try? box.decodeIfPresent(String.self, forKey: .level)
        name = try box.decode(String.self, forKey: .name)
        length = try box.decode(Int.self, forKey: .length)
        tasks = try box.decode([ChallengeTask].self, forKey: .tasks)
        guard (1...365).contains(length), !tasks.isEmpty, Set(tasks.map(\.id)).count == tasks.count else {
            throw DecodingError.dataCorruptedError(forKey: .tasks, in: box, debugDescription: "Invalid challenge length or tasks")
        }
        removedTasks = try box.decodeIfPresent([ChallengeTask].self, forKey: .removedTasks) ?? []
        tasksChangedAt = try box.decodeIfPresent(Date.self, forKey: .tasksChangedAt)
        colorName = try box.decodeIfPresent(String.self, forKey: .colorName) ?? ChallengeColor.pink.rawValue
        startsOn = try box.decode(CalendarDay.self, forKey: .startsOn)
        reminderMinutes = try? box.decodeIfPresent(Int.self, forKey: .reminderMinutes)
        dayEndsAt = (try? box.decode(Int.self, forKey: .dayEndsAt)) ?? 0
        ruleName = try box.decodeIfPresent(String.self, forKey: .ruleName) ?? MissRule.ask.rawValue
        startingPages = try box.decodeIfPresent([String: Int].self, forKey: .startingPages) ?? [:]
        earlierTries = try box.decodeIfPresent([Try].self, forKey: .earlierTries) ?? []
        keptGoing = try box.decodeIfPresent(Set<CalendarDay>.self, forKey: .keptGoing) ?? []
        showsOnTimeline = (try? box.decode(Bool.self, forKey: .showsOnTimeline)) ?? true
        createdAt = (try? box.decode(Date.self, forKey: .createdAt)) ?? .distantPast
        leftAt = try box.decodeIfPresent(Date.self, forKey: .leftAt)
        hasSeenEnd = (try? box.decode(Bool.self, forKey: .hasSeenEnd)) ?? false
        deletedAt = try box.decodeIfPresent(Date.self, forKey: .deletedAt)
        changedAt = (try? box.decode(Date.self, forKey: .changedAt)) ?? createdAt
    }
}

/// One thing to do every day of a challenge.
struct ChallengeTask: Identifiable, Hashable, Codable {
    static let maxNameLength = 40

    var id = UUID()
    private var kindName: String
    var kind: Kind {
        get { Kind(rawValue: kindName) ?? .other }
        set { if newValue != kind { kindName = newValue.rawValue } }
    }
    var name: String
    /// How much, in `unit`. `nil` when it's just done or not.
    var amount: Double?
    private var unitName: String?
    var unit: Unit? {
        get { unitName.flatMap(Unit.init(rawValue:)) }
        set { if newValue != unit { unitName = newValue?.rawValue } }
    }

    var canMatchNote: Bool { kindName == kind.rawValue && unitName == unit?.rawValue }
    /// A few words under the name, like "No alcohol".
    var detail: String?
    var addedOn: CalendarDay?
    var removedOn: CalendarDay?

    /// What kind of thing it is. It decides the icon, what counts without
    /// being asked, and what the little person on the island does.
    enum Kind: String, Codable, CaseIterable, Identifiable {
        case workout, outdoorWorkout, walk, water, read, eatWell, noAlcohol, photo, sleep, skincare, mindful, noSpend, journal, other

        var id: String { rawValue }

        var symbol: String {
            switch self {
            case .workout:        "dumbbell"
            case .outdoorWorkout: "sun.max"
            case .walk:           "figure.walk"
            case .water:          "drop"
            case .read:           "book"
            case .eatWell:        "fork.knife"
            case .noAlcohol:      "wineglass"
            case .photo:          "camera"
            case .sleep:          "moon"
            case .skincare:       "face.smiling"
            case .mindful:        "leaf"
            case .noSpend:        "creditcard"
            case .journal:        "pencil.line"
            case .other:          "checkmark.circle"
            }
        }

        init(from decoder: Decoder) throws {
            self = Kind(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .other
        }
    }

    enum Unit: String, Codable, CaseIterable, Identifiable {
        case minutes, gallons, liters, ounces, pages, steps, hours, times

        var id: String { rawValue }

        func text(_ amount: Double) -> String {
            let number = amount.formatted(.number.precision(.fractionLength(0...1)))
            let isOne = amount == 1
            return switch self {
            case .minutes: "\(number) min"
            case .gallons: isOne ? "1 gallon" : "\(number) gallons"
            case .liters:  isOne ? "1 liter" : "\(number) liters"
            case .ounces:  "\(number) oz"
            case .pages:   isOne ? "1 page" : "\(number) pages"
            case .steps:   isOne ? "1 step" : "\(number) steps"
            case .hours:   isOne ? "1 hour" : "\(number) hours"
            case .times:   isOne ? "Once" : "\(number) times"
            }
        }
    }

    /// "45 min", "1 gallon" or "No alcohol".
    var amountText: String? {
        if let amount, let unit { return [unit.text(amount), detail].compactMap(\.self).joined(separator: ", ") }
        return detail
    }
}

extension ChallengeTask {
    private enum CodingKeys: String, CodingKey {
        case id, kindName = "kind", name, amount, unitName = "unit", detail, addedOn, removedOn
    }

    init(id: UUID = UUID(), kind: Kind, name: String, amount: Double? = nil, unit: Unit? = nil,
         detail: String? = nil, addedOn: CalendarDay? = nil, removedOn: CalendarDay? = nil) {
        (self.id, kindName, self.name) = (id, kind.rawValue, name)
        (self.amount, unitName, self.detail) = (amount, unit?.rawValue, detail)
        (self.addedOn, self.removedOn) = (addedOn, removedOn)
    }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        kindName = try box.decodeIfPresent(String.self, forKey: .kindName) ?? Kind.other.rawValue
        name = try box.decode(String.self, forKey: .name)
        amount = try box.decodeIfPresent(Double.self, forKey: .amount)
        unitName = try box.decodeIfPresent(String.self, forKey: .unitName)
        detail = try box.decodeIfPresent(String.self, forKey: .detail)
        addedOn = try box.decodeIfPresent(CalendarDay.self, forKey: .addedOn)
        removedOn = try box.decodeIfPresent(CalendarDay.self, forKey: .removedOn)
    }
}

extension Challenge.Try {
    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        start = try box.decode(CalendarDay.self, forKey: .start)
        end = try box.decode(CalendarDay.self, forKey: .end)
        tasks = try box.decodeIfPresent([ChallengeTask].self, forKey: .tasks)
    }
}
