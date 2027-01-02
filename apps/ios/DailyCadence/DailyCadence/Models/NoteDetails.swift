import Foundation

/// What a mood, meal, sleep or book note holds besides its words, plus a
/// checklist, which any note can have. Every part is optional: a note is
/// never refused because something wasn't filled in.
struct NoteDetails: Codable, Hashable {
    var mood: Mood?
    /// What stood out: "Calm", "Tired", or the user's own words.
    var feelings: [String]?
    var meal: Meal?
    var sleepMinutes: Int?
    var sleepQuality: SleepQuality?
    var author: String?
    var pagesRead: Int?
    var bookStatus: BookStatus?
    /// `nil` on books written about before there were covers, and when the
    /// user took it off.
    var cover: BookCover?
    /// How long the book is.
    var pageCount: Int?
    /// `nil` is both.
    var cardShows: BookCover.Shows?
    var checklist: [ChecklistItem]?
    /// What a watch, ring or band recorded during this workout.
    var health: HealthSummary?
    /// The user took the recorded numbers off. They aren't added again.
    var healthHidden: Bool?
    /// The day a Timeline card came from.
    var challenge: ChallengeCard?

    struct ChallengeCard: Codable, Hashable {
        let challengeId: UUID
        let name: String
        let dayNumber: Int
        let day: CalendarDay
        var tasksDone: Int
        var total: Int
        let color: ChallengeColor
        var mark: ChallengeDay.Mark

        var title: String { "\(name), day \(dayNumber)" }
        var summary: String { tasksDone == total ? "All \(total) done" : "\(tasksDone) of \(total) done" }
    }

    enum Mood: Int, Codable, CaseIterable, Identifiable {
        case awful = 1, low, okay, good, great
        var id: Int { rawValue }
        var title: String {
            switch self {
            case .awful: "Awful"
            case .low: "Low"
            case .okay: "Okay"
            case .good: "Good"
            case .great: "Great"
            }
        }
    }

    enum Meal: String, Codable, CaseIterable, Identifiable {
        case breakfast, lunch, dinner, snack
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }

    enum SleepQuality: String, Codable, CaseIterable, Identifiable {
        case poor, fair, good, great
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }

    enum BookStatus: String, Codable, CaseIterable, Identifiable {
        case reading, finished
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }

    struct ChecklistItem: Codable, Hashable, Identifiable {
        var id = UUID()
        var text: String
        var isDone = false
    }

    static let suggestedFeelings = ["Calm", "Focused", "Grateful", "Tired", "Stressed", "Excited"]

    /// Without blank items and empty lists, or nil when nothing is left.
    /// This is what gets saved.
    var cleaned: NoteDetails? {
        var copy = self
        func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
        copy.feelings = feelings?.map(trimmed).filter { !$0.isEmpty }
        if copy.feelings?.isEmpty == true { copy.feelings = nil }
        copy.checklist = checklist?.compactMap { item in
            var item = item
            item.text = trimmed(item.text)
            return item.text.isEmpty ? nil : item
        }
        if copy.checklist?.isEmpty == true { copy.checklist = nil }
        copy.author = author.map(trimmed)
        if copy.author?.isEmpty == true { copy.author = nil }
        if (sleepMinutes ?? 0) <= 0 { copy.sleepMinutes = nil }
        if (pagesRead ?? 0) <= 0 { copy.pagesRead = nil }
        if (pageCount ?? 0) <= 0 { copy.pageCount = nil }
        if healthHidden == false { copy.healthHidden = nil }
        return copy == NoteDetails() ? nil : copy
    }

    /// The title a note gets when the user doesn't write one: "Good",
    /// "Breakfast", "Slept 7h 20m". Stored as the real title, so older
    /// versions of the app and search show it too.
    func autoTitle(for type: NoteType) -> String? {
        switch type {
        case .mood: mood?.title
        case .meal: meal?.title
        case .sleep: sleepMinutes.flatMap { $0 > 0 ? "Slept \(Self.length($0))" : nil }
        default: nil
        }
    }

    /// The short line under the title on a card. Leaves out what the title
    /// already says.
    func summary(for type: NoteType, title: String) -> String? {
        if let challenge { return challenge.summary }
        var parts: [String] = []
        func add(_ text: String?) { if let text, text != title { parts.append(text) } }
        switch type {
        case .mood:
            add(mood?.title)
            feelings?.forEach { add($0) }
        case .meal:
            add(meal?.title)
        case .sleep:
            if let sleepMinutes, autoTitle(for: .sleep) != title { add(Self.length(sleepMinutes)) }
            add(sleepQuality.map { "\($0.title) sleep" })
        case .book:
            add(author)
            // "312 pages" once it's finished says how long it was.
            if let pagesRead, let pageCount, pagesRead < pageCount { add("\(pagesRead) of \(pageCount) pages") }
            else { add(pagesRead.map { $0 == 1 ? "1 page" : "\($0) pages" }) }
            add(bookStatus?.title)
        default: break
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    static func length(_ minutes: Int) -> String {
        let (hours, rest) = (minutes / 60, minutes % 60)
        if hours == 0 { return "\(rest)m" }
        return rest == 0 ? "\(hours)h" : "\(hours)h \(rest)m"
    }
}

extension MockNote {
    var isChallengeCard: Bool { details?.challenge != nil }
}
