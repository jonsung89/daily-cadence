import Foundation

/// Only the answers the island needs. Days include previous tries.
@MainActor
protocol IslandChallengeSource {
    var challenges: [Challenge] { get }
    var hasLoaded: Bool { get }
    var loadFailed: Bool { get }
    func allDays(_ id: UUID) -> [ChallengeDay]
    func day(_ id: UUID, on day: CalendarDay) -> ChallengeDay
    func today(for challenge: Challenge) -> CalendarDay
    /// The newest days from the server. False when they couldn't be read.
    func loadLatest() async -> Bool
}

extension ChallengeStore: IslandChallengeSource {}

extension IslandChallengeSource {
    var ready: Bool { hasLoaded && !loadFailed }

    var weeklyTasks: Int {
        challenges.reduce(0) { total, challenge in
            total + (challenge.status(today: today(for: challenge)) == .active ? challenge.tasks.count * 7 : 0)
        }
    }

    /// A fresh check comes first. Re-read just today's row when the clock ticks.
    var activities: [IslandRoutine] {
        guard ready else { return [] }
        var latest: [IslandRoutine: Date] = [:]
        for challenge in challenges {
            let today = today(for: challenge)
            guard challenge.status(today: today) == .active else { continue }
            let row = day(challenge.id, on: today)
            for task in challenge.tasks(on: today) {
                guard let entry = row.entries[task.id], entry.isDone else { continue }
                for act in IslandRoutine.forTask(task.kind) {
                    latest[act] = max(latest[act] ?? .distantPast, entry.changedAt)
                }
            }
        }
        return latest.sorted {
            $0.value == $1.value ? $0.key.rawValue < $1.key.rawValue : $0.value > $1.value
        }.map(\.key)
    }
}

extension Island {
    /// Count the entries themselves. A task removed from the plan still
    /// counts on every day it was done.
    struct ChallengeGrowth {
        struct Row {
            let challenge: Challenge
            var months: [String: Int] = [:]
            var count: Int { months.values.reduce(0, +) }
        }
        var rows: [Row] = []
        var props = IslandProps()
        var nextProps = IslandProps()

        init() {}

        init(_ source: any IslandChallengeSource, island: Island, end: CalendarDay? = nil) {
            // Missing answers must leave the saved checks in place. Goals
            // can still grow while this phone waits for challenge days.
            guard source.ready else { return }
            var reading: Set<CalendarDay> = [], nextReading: Set<CalendarDay> = []
            for challenge in source.challenges.sorted(by: {
                ($0.createdAt, $0.id.uuidString) < ($1.createdAt, $1.id.uuidString)
            }) {
                var row = Row(challenge: challenge)
                for day in source.allDays(challenge.id) where day.day >= island.start {
                    if let end, day.day >= end { continue }
                    let count = day.entries.values.count { $0.isDone }
                    guard count > 0 else { continue }
                    row.months[day.day.monthStart.string, default: 0] += count
                    for task in challenge.tasks(on: day.day) where day.isDone(task.id) {
                        if day.day.year > island.year && end == nil {
                            nextProps.earn(task.kind)
                            if task.kind == .read { nextReading.insert(day.day) }
                        } else {
                            props.earn(task.kind)
                            if task.kind == .read { reading.insert(day.day) }
                        }
                    }
                }
                let here = island.plots.contains { $0.goalId == challenge.id }
                let starts = challenge.startsOn.year <= island.year && challenge.endsOn >= island.start
                if here || row.count > 0 || (starts && challenge.leftAt == nil) { rows.append(row) }
            }
            props.books = min(8, (reading.count + 9) / 10)
            nextProps.books = min(8, (nextReading.count + 9) / 10)
        }
    }

    /// The lighter paper and the deeper color of the same challenge.
    static func colors(for color: ChallengeColor) -> (flower: String, fruit: String) {
        switch color {
        case .pink: ("#f4a6bd", "#8f2848")
        case .berry: ("#ae7189", "#70173d")
        case .lilac: ("#cdc1e1", "#573c86")
        case .sage: ("#aec6ba", "#3f6152")
        case .ocean: ("#89b3c8", "#1f5673")
        case .forest: ("#759480", "#2f5a3c")
        case .clay: ("#d49f85", "#8a4425")
        case .graphite: ("#fff9ef", "#48494e")
        }
    }
}

/// Kept even after leaving a challenge or taking a check back.
nonisolated struct IslandProps: Hashable, Codable {
    var mat = false
    var water = false
    var bench = false
    var books = 0

    mutating func earn(_ kind: ChallengeTask.Kind) {
        switch kind {
        case .workout: mat = true
        case .water: water = true
        case .walk, .outdoorWorkout: bench = true
        default: break
        }
    }

    mutating func include(_ other: Self) {
        mat = mat || other.mat
        water = water || other.water
        bench = bench || other.bench
        books = min(8, max(books, other.books))
    }

    init() {}

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        mat = (try? box.decode(Bool.self, forKey: .mat)) ?? false
        water = (try? box.decode(Bool.self, forKey: .water)) ?? false
        bench = (try? box.decode(Bool.self, forKey: .bench)) ?? false
        books = min(8, max(0, (try? box.decode(Int.self, forKey: .books)) ?? 0))
    }
}
