import Foundation

/// What Progress needs to know about a note, and nothing else.
struct LookBackNote: Codable, Hashable {
    var occurredAt: Date
    var type: NoteType
    var title: String
    var details: NoteDetails?
    /// An older sleep note's "7h 20m".
    var stat: String?
    /// How far a run or walk was, by `GoalSource`. 0 when it wasn't recorded.
    var distances: [String: Double]?
    /// The exercises lifted with weight.
    var lifts: [UUID]?

    var sleepMinutes: Int? {
        if let minutes = details?.sleepMinutes, minutes > 0 { return minutes }
        guard type == .sleep, let match = stat?.wholeMatch(of: /(?:(\d{1,2})\s*h)?\s*(?:(\d{1,2})\s*m)?/) else { return nil }
        let minutes = (match.1.flatMap { Int($0) } ?? 0) * 60 + (match.2.flatMap { Int($0) } ?? 0)
        return minutes > 0 && minutes < 24 * 60 ? minutes : nil
    }
}

extension LookBackNote {
    /// A workout or activity, if it has a run, a walk or a lift in it.
    init?(move note: MockNote) {
        guard let at = note.occurredAt else { return nil }
        let distances = GoalSource.distances(note)
        let lifts = note.workoutEntries.filter { $0.sets.contains { ($0.weightKg ?? 0) > 0 } }.compactMap(\.exerciseId)
        guard !distances.isEmpty || !lifts.isEmpty else { return nil }
        self.init(
            occurredAt: at, type: note.type, title: "",
            distances: distances.isEmpty ? nil : Dictionary(uniqueKeysWithValues: distances.map { ($0.key.rawValue, $0.value) }),
            lifts: lifts.isEmpty ? nil : lifts
        )
    }
}

/// Something Progress looks back on.
enum ProgressTopic: String, CaseIterable, Identifiable {
    case sleep, steps, workouts, mood, books, writing, heart, energy

    var id: Self { self }

    var title: String {
        switch self {
        case .sleep: "Sleep"
        case .steps: "Steps"
        case .workouts: "Workouts"
        case .mood: "Mood"
        case .books: "Books"
        case .writing: "Days you wrote"
        case .heart: "Resting heart rate"
        case .energy: "Active energy"
        }
    }

    var symbol: String {
        switch self {
        case .sleep: "moon.zzz"
        case .steps: "figure.walk"
        case .workouts: "dumbbell"
        case .mood: "face.smiling"
        case .books: "book"
        case .writing: "square.and.pencil"
        case .heart: "heart"
        case .energy: "flame"
        }
    }

    /// Added up rather than averaged.
    var isCount: Bool { self == .workouts || self == .writing }
}

/// Looking back at a stretch of days. Everything takes the day it is, so it
/// can be tested.
enum LookBack {
    /// One value per day.
    typealias Days = [Date: Double]

    struct Comparison: Equatable {
        let now: Double
        /// The 30 days before. `nil` when there's too little to compare.
        let before: Double?
    }

    static let window = 30
    /// Fewer days than this say little about a month.
    static let enough = 5

    // MARK: Days

    static func moods(_ notes: [LookBackNote], calendar: Calendar = .current) -> Days {
        let rated = notes.compactMap { note in note.details?.mood.map { (calendar.startOfDay(for: note.occurredAt), Double($0.rawValue)) } }
        return Dictionary(grouping: rated, by: \.0).mapValues { day in day.reduce(0) { $0 + $1.1 } / Double(day.count) }
    }

    /// Hours. A recorded night wins over a note about it.
    static func sleep(_ notes: [LookBackNote], recorded: Days, calendar: Calendar = .current) -> Days {
        var days: Days = [:]
        for note in notes { if let minutes = note.sleepMinutes { days[calendar.startOfDay(for: note.occurredAt)] = Double(minutes) / 60 } }
        return days.merging(recorded) { $1 }
    }

    static func counts(_ dates: [Date], calendar: Calendar = .current) -> Days {
        Dictionary(grouping: dates) { calendar.startOfDay(for: $0) }.mapValues { Double($0.count) }
    }

    // MARK: Then and now

    /// The last 30 days and the 30 before. Counts are added up, the rest
    /// averaged. `includesToday` is off for things that aren't finished yet,
    /// like steps.
    static func compare(_ days: Days, isCount: Bool, includesToday: Bool = true, today: Date, calendar: Calendar = .current) -> Comparison? {
        let end = calendar.startOfDay(for: today)
        func values(from first: Int, to last: Int) -> [Double] {
            (first...last).compactMap { calendar.date(byAdding: .day, value: -$0, to: end).flatMap { days[$0] } }
        }
        let shift = includesToday ? 0 : 1
        let now = values(from: shift, to: window - 1 + shift), before = values(from: window + shift, to: 2 * window - 1 + shift)
        guard !now.isEmpty else { return nil }
        func total(_ values: [Double]) -> Double { isCount ? values.reduce(0, +) : values.reduce(0, +) / Double(values.count) }
        let isEnough = isCount ? !before.isEmpty : now.count >= enough && before.count >= enough
        return Comparison(now: total(now), before: isEnough ? total(before) : nil)
    }

    /// The values of the last 30 days. Notes can be planned ahead, and those
    /// days haven't happened yet.
    static func recent(_ days: Days, today: Date, calendar: Calendar = .current) -> [Double] {
        let end = calendar.startOfDay(for: today)
        guard let since = calendar.date(byAdding: .day, value: -window, to: end) else { return [] }
        return days.filter { $0.key > since && $0.key <= end }.map(\.value)
    }

    /// The latest day there is within the last year, and the shortest stretch
    /// that shows it. For something that hasn't been logged in a while.
    static func latest(_ days: Days, includesToday: Bool = true, today: Date, calendar: Calendar = .current) -> (day: Date, span: Span)? {
        let end = calendar.startOfDay(for: today)
        let past = days.filter { includesToday ? $0.key <= end : $0.key < end }
        guard let day = past.keys.max(),
              let span = Span.allCases.first(where: { !bars(past, span: $0, isCount: true, today: end, calendar: calendar).isEmpty }) else { return nil }
        return (day, span)
    }

    // MARK: Mood

    /// "Mostly good" when most days were, or the average when they weren't.
    static func moodTitle(_ moods: [Double]) -> String? {
        guard !moods.isEmpty else { return nil }
        let rounded = moods.map { Int($0.rounded()) }
        if let most = Dictionary(grouping: rounded, by: { $0 }).max(by: { $0.value.count < $1.value.count }), most.value.count * 2 >= moods.count,
           let mood = NoteDetails.Mood(rawValue: most.key) {
            return moods.count == 1 ? mood.title : "Mostly \(mood.title.lowercased())"
        }
        return NoteDetails.Mood(rawValue: Int((moods.reduce(0, +) / Double(moods.count)).rounded())).map { "\($0.title) on average" }
    }

    struct Pattern: Equatable {
        /// "Usually better on days you work out."
        let text: String
        let with: Double, without: Double
        let daysWith: Int, daysWithout: Int
    }

    /// What good days have in common, when it's clear enough to say. The
    /// strongest one only.
    static func pattern(moods: Days, candidates: [(text: String, days: Set<Date>)]) -> Pattern? {
        candidates.compactMap { candidate -> Pattern? in
            let with = moods.filter { candidate.days.contains($0.key) }.map(\.value), without = moods.filter { !candidate.days.contains($0.key) }.map(\.value)
            guard with.count >= 6, without.count >= 6 else { return nil }
            let a = with.reduce(0, +) / Double(with.count), b = without.reduce(0, +) / Double(without.count)
            guard a - b >= 0.5 else { return nil }
            return Pattern(text: candidate.text, with: a, without: b, daysWith: with.count, daysWithout: without.count)
        }
        .max { $0.with - $0.without < $1.with - $1.without }
    }

    // MARK: Books

    struct Book: Identifiable, Hashable {
        var id: String { title.lowercased() }
        let title: String
        let author: String?
        let day: Date
        var cover: BookCover?
    }

    /// Finished in a stretch of time, newest first, each book once.
    static func finished(_ notes: [LookBackNote], in range: Range<Date>) -> [Book] {
        books(notes.filter { $0.details?.bookStatus == .finished && range.contains($0.occurredAt) })
    }

    /// Written about lately and not finished since.
    static func reading(_ notes: [LookBackNote], since: Date) -> [Book] {
        let done = Set(notes.filter { $0.details?.bookStatus == .finished }.map { $0.title.lowercased() })
        return books(notes.filter { $0.details?.bookStatus == .reading && $0.occurredAt >= since && !done.contains($0.title.lowercased()) })
    }

    private static func books(_ notes: [LookBackNote]) -> [Book] {
        var books: [Book] = [], places: [String: Int] = [:]
        for note in notes.filter({ $0.type == .book && !$0.title.isEmpty }).sorted(by: { $0.occurredAt > $1.occurredAt }) {
            let book = Book(title: note.title.trimmingCharacters(in: .whitespaces), author: note.details?.author, day: note.occurredAt, cover: note.details?.cover)
            if let place = places[book.id] {
                // Read before, and the older note is the one with the cover.
                if books[place].cover == nil { books[place].cover = book.cover }
            } else {
                places[book.id] = books.count
                books.append(book)
            }
        }
        return books
    }

    // MARK: Charts

    enum Span: String, CaseIterable, Identifiable {
        case month, threeMonths, year
        var id: Self { self }
        var title: String {
            switch self {
            case .month: "Month"
            case .threeMonths: "3 months"
            case .year: "Year"
            }
        }
        /// How many days, weeks or months it shows.
        var count: Int { self == .month ? 30 : self == .threeMonths ? 13 : 12 }
        var unit: Calendar.Component { self == .month ? .day : self == .threeMonths ? .weekOfYear : .month }
    }

    struct Bar: Identifiable, Hashable {
        var id: Date { start }
        let start: Date
        let value: Double
    }

    static func bars(_ days: Days, span: Span, isCount: Bool, today: Date, calendar: Calendar = .current) -> [Bar] {
        guard let current = calendar.dateInterval(of: span.unit, for: today)?.start,
              let first = calendar.date(byAdding: span.unit, value: 1 - span.count, to: current) else { return [] }
        let shown = days.filter { $0.key >= first && $0.key <= today }
        return Dictionary(grouping: shown) { calendar.dateInterval(of: span.unit, for: $0.key)?.start ?? $0.key }
            .map { Bar(start: $0.key, value: $0.value.reduce(0) { $0 + $1.value } / (isCount ? 1 : Double($0.value.count))) }
            .sorted { $0.start < $1.start }
    }

    // MARK: Strength

    struct Strength: Equatable {
        let metric: ExerciseProgressModel.Metric
        /// The best of the last four weeks it was done.
        let latest: ExerciseProgressModel.DayPoint
        let first: ExerciseProgressModel.DayPoint
        let best: ExerciseProgressModel.DayPoint
        let points: [ExerciseProgressModel.DayPoint]
        var gain: Double { latest.value - first.value }
    }

    /// The last year of one exercise.
    static func strength(_ samples: [WorkoutSetSample], today: Date, calendar: Calendar = .current) -> Strength? {
        guard let start = calendar.date(byAdding: .year, value: -1, to: today) else { return nil }
        let recent = samples.filter { $0.occurredAt >= start && $0.occurredAt <= today }
        guard let metric = ExerciseProgressModel.availableMetrics(recent).first else { return nil }
        let points = ExerciseProgressModel.dayPoints(recent, metric: metric, calendar: calendar)
        guard let first = points.first, let last = points.last, let lately = calendar.date(byAdding: .day, value: -28, to: last.day),
              let latest = points.filter({ $0.day > lately || $0.day == last.day }).max(by: { $0.value < $1.value }),
              let best = points.max(by: { $0.value < $1.value }) else { return nil }
        return Strength(metric: metric, latest: latest, first: first, best: best, points: points)
    }

    /// "February", or "last February" when it's nearly that month again.
    static func since(_ day: Date, today: Date, calendar: Calendar = .current) -> String {
        let month = calendar.standaloneMonthSymbols[calendar.component(.month, from: day) - 1]
        let months = calendar.dateComponents([.month], from: day, to: today).month ?? 0
        return months >= 10 ? "last \(month)" : month
    }
}
