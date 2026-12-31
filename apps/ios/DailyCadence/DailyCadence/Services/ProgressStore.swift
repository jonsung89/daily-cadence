import Foundation
import Observation
import OSLog

/// What Progress looks back on: a narrow copy of the last year of notes, every
/// book, run and walk before that, plus Health. Kept on the phone so the screen opens at once and works
/// without a connection.
@Observable
@MainActor
final class ProgressStore {
    static let shared = ProgressStore(root: defaultRoot)

    private struct Saved: Codable {
        /// When each note of the last year was, and its type.
        var marks: [Mark] = []
        /// Moods, nights and books since the start of last year, and the
        /// last year's runs, walks and lifts.
        var notes: [LookBackNote] = []
        var older: Older?
    }

    /// Books, runs and walks from before what `notes` covers. They hardly ever
    /// change, so they aren't fetched along with the rest every time.
    struct Older: Codable, Equatable {
        /// Everything before these is here, and nothing after.
        var booksUntil: Date
        var movesUntil: Date
        var notes: [LookBackNote]
    }

    struct Mark: Codable, Hashable {
        var at: Date
        var type: NoteType
    }

    private(set) var marks: [Mark] = []
    /// Books, runs and walks of all years, the rest of the last one or two.
    private(set) var notes: [LookBackNote] = []
    private(set) var hasLoaded = false
    private(set) var loadFailed = false
    /// History of the exercises looked at so far.
    private(set) var history: [UUID: [WorkoutSetSample]] = [:]
    /// Exercises whose history couldn't be fetched.
    private(set) var failedHistory: Set<UUID> = []
    /// The first photo of notes asked for so far. `nil` inside for a note
    /// without one.
    private(set) var photos: [UUID: GoalSummary.Photo?] = [:]
    /// Goes up whenever it's worth asking for a history again.
    private(set) var historyAttempt = 0

    @ObservationIgnored private var userId: UUID?
    @ObservationIgnored private var isStale = true
    @ObservationIgnored private var older: Older?
    @ObservationIgnored private var olderIsStale = false
    @ObservationIgnored private var olderChanges = 0
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var isLoading = false
    /// Goes up with every sign-out, so work for the last user can't hold up
    /// the next.
    @ObservationIgnored private var session = 0
    private let root: URL?
    /// The marks since the first date and the notes since the second.
    private let fetch: (UUID, Date, Date) async throws -> ([Mark], [LookBackNote])
    /// The moves before the first date and the books before the second.
    private let fetchOlder: (UUID, Date, Date) async throws -> [LookBackNote]
    private let fetchHistory: (UUID, UUID) async throws -> [WorkoutSetSample]
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "ProgressStore")

    init(
        root: URL?, fetchHistory: ((UUID, UUID) async throws -> [WorkoutSetSample])? = nil,
        fetchOlder: ((UUID, Date, Date) async throws -> [LookBackNote])? = nil,
        fetch: ((UUID, Date, Date) async throws -> ([Mark], [LookBackNote]))? = nil
    ) {
        self.root = root
        self.fetchHistory = fetchHistory ?? { try await ExerciseRepository.shared.fetchHistory(exerciseId: $0, userId: $1) }
        // A test that stands in for one stands in for both.
        self.fetchOlder = fetchOlder ?? (fetch != nil ? { _, _, _ in [] } : { try await Self.fetchOlderNotes(userId: $0, movesUntil: $1, booksUntil: $2) })
        self.fetch = fetch ?? { try await Self.fetchNotes(userId: $0, yearAgo: $1, lastYear: $2) }
    }

    private static func fetchNotes(userId: UUID, yearAgo: Date, lastYear: Date) async throws -> ([Mark], [LookBackNote]) {
        async let marks = NotesRepository.shared.fetchMarks(userId: userId, since: yearAgo)
        async let notes = NotesRepository.shared.fetchLookBack(userId: userId, types: [.mood, .sleep, .book], since: lastYear)
        async let moves = NotesRepository.shared.fetchMoves(userId: userId, since: yearAgo)
        return try await (marks, notes + moves)
    }

    private static func fetchOlderNotes(userId: UUID, movesUntil: Date, booksUntil: Date) async throws -> [LookBackNote] {
        let start = Date(timeIntervalSince1970: 0)
        async let books = NotesRepository.shared.fetchLookBack(userId: userId, types: [.book], since: start, before: booksUntil)
        async let moves = NotesRepository.shared.fetchMoves(userId: userId, since: start, before: movesUntil)
        return try await books + moves.compactMap { move in
            // Strength only looks at the last year.
            var move = move
            move.lifts = nil
            return move.distances == nil ? nil : move
        }
    }

    private static var defaultRoot: URL? {
        guard !DevFlags.isUnitTesting else { return nil }
        return URL.applicationSupportDirectory.appending(path: "Progress", directoryHint: .isDirectory)
    }

    /// A saved or deleted note changes what's here.
    func markStale() { isStale = true }

    /// A note on one of these days was added, changed or removed. The years
    /// before the last are only fetched again when it's about them.
    /// Remembered in a file, since Progress may not be opened until the app
    /// has been closed and started again.
    func noteChanged(on days: [Date?]) {
        let recent = max(Date.now.addingTimeInterval(-365 * 86_400), older.map { max($0.movesUntil, $0.booksUntil) } ?? .distantPast)
        guard days.contains(where: { $0.map { $0 < recent } ?? false }) else { return }
        olderIsStale = true
        olderChanges += 1
        guard let root, let olderChangedFile else { return }
        try? FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try? Data().write(to: olderChangedFile)
    }

    private var olderChangedFile: URL? { root?.appending(path: "older-changed") }

    /// Fetches when something changed or it's been a while.
    func load(userId: UUID, force: Bool = false) async {
        open(for: userId)
        guard !isLoading, force || isStale || loadedAt < .now - 600 else { return }
        isLoading = true
        let session = session
        defer { if self.session == session { isLoading = false } }
        let calendar = Calendar.current, today = calendar.startOfDay(for: .now)
        guard let yearAgo = calendar.date(byAdding: .day, value: -366, to: today),
              let lastYear = calendar.date(from: DateComponents(year: calendar.component(.year, from: today) - 1)) else { return }
        // The same copy does for a week. What was logged since then is
        // fetched with the rest, so there's no gap in between.
        let known = older.flatMap { older in
            force || olderIsStale || older.movesUntil < yearAgo - 7 * 86_400 || older.booksUntil != lastYear ? nil : older
        }
        // A change that's still being sent, or made while this is on its way,
        // isn't in the answer yet.
        let changes = olderChanges, hasUnsent = !TimelineStore.shared.unsentNoteIds.isEmpty
        isStale = false
        do {
            async let recent = fetch(userId, known?.movesUntil ?? yearAgo, lastYear)
            let older: Older
            if let known { older = known } else {
                older = Older(booksUntil: lastYear, movesUntil: yearAgo, notes: try await fetchOlder(userId, yearAgo, lastYear))
            }
            let (marks, notes) = try await recent
            let saved = Saved(marks: marks, notes: notes, older: older)
            guard self.session == session else { return }
            (self.marks, self.notes, self.older) = (saved.marks, saved.notes + older.notes, older)
            (hasLoaded, loadFailed, loadedAt) = (true, false, .now)
            if known == nil, olderIsStale, !hasUnsent, olderChanges == changes {
                olderIsStale = false
                if let olderChangedFile { try? FileManager.default.removeItem(at: olderChangedFile) }
            }
            (history, failedHistory, photos) = ([:], [], [:])
            historyAttempt += 1
            if let file = file(for: userId) {
                try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
                try? JSONEncoder().encode(saved).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            }
        } catch {
            guard self.session == session else { return }
            (isStale, loadFailed) = (true, true)
            log.error("Couldn't load: \(error.localizedDescription)")
        }
    }

    /// Fetches one exercise once per load.
    func loadHistory(of exerciseId: UUID) async {
        guard let userId, history[exerciseId] == nil else { return }
        let session = session, attempt = historyAttempt
        do {
            let samples = try await fetchHistory(exerciseId, userId)
            guard self.session == session else { return }
            history[exerciseId] = samples
            failedHistory.remove(exerciseId)
        } catch {
            // Cancelled, or being asked for again already.
            guard self.session == session, historyAttempt == attempt, !Task.isCancelled else { return }
            failedHistory.insert(exerciseId)
            log.error("Couldn't load an exercise: \(error.localizedDescription)")
        }
    }

    /// Fetches each note's photo once per load.
    func loadPhotos(of noteIds: [UUID]) async {
        let missing = noteIds.filter { photos[$0] == nil }
        guard let userId, !missing.isEmpty else { return }
        let session = session
        guard let found = try? await NotesRepository.shared.fetchPhotos(userId: userId, noteIds: missing), self.session == session else { return }
        for id in missing { photos.updateValue(found[id], forKey: id) }
    }

    func retryHistory(of exerciseId: UUID) {
        failedHistory.remove(exerciseId)
        historyAttempt += 1
    }

    private func open(for userId: UUID) {
        guard self.userId != userId else { return }
        let hasChanged = olderIsStale
        resetForUserChange()
        self.userId = userId
        olderIsStale = hasChanged || olderChangedFile.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        // Asked for before it was clear whose it is.
        historyAttempt += 1
        if let file = file(for: userId), let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            (marks, notes, older, hasLoaded) = (saved.marks, saved.notes + (saved.older?.notes ?? []), saved.older, true)
        }
    }

    func resetForUserChange() {
        session += 1
        isLoading = false
        (marks, notes, history, failedHistory, photos) = ([], [], [:], [], [:])
        (older, olderIsStale) = (nil, false)
        (userId, hasLoaded, loadFailed, isStale, loadedAt) = (nil, false, false, true, .distantPast)
    }

    /// Takes the copy off the phone.
    func erase(userId: UUID) {
        if self.userId == userId { resetForUserChange() }
        if let file = file(for: userId) { try? FileManager.default.removeItem(at: file) }
    }

    private func file(for userId: UUID) -> URL? { root?.appending(path: "\(userId.uuidString.lowercased()).json") }

    // MARK: - What there is to see

    func days(_ topic: ProgressTopic, health: [HealthDayMetrics]) -> LookBack.Days {
        func recorded(_ value: (HealthDayMetrics) -> Double?) -> LookBack.Days {
            Dictionary(health.compactMap { day in value(day).map { (day.day, $0) } }, uniquingKeysWith: { $1 })
        }
        switch topic {
        case .sleep: return LookBack.sleep(notes, recorded: recorded(\.sleepHours))
        case .steps: return recorded { $0.steps.map(Double.init) }
        case .energy: return recorded(\.activeEnergyKcal)
        case .heart: return recorded(\.restingHeartRate)
        case .workouts: return LookBack.counts(marks.filter { $0.type == .workout && $0.at <= .now }.map(\.at))
        case .mood: return LookBack.moods(notes)
        case .writing: return LookBack.counts(marks.filter { $0.at <= .now }.map(\.at)).mapValues { _ in 1 }
        case .books: return [:]
        }
    }

    /// What good days have in common lately.
    func moodPattern(health: [HealthDayMetrics]) -> LookBack.Pattern? {
        let calendar = Calendar.current
        guard let since = calendar.date(byAdding: .day, value: -90, to: .now) else { return nil }
        func days(_ type: NoteType) -> Set<Date> { Set(marks.filter { $0.type == type }.map { calendar.startOfDay(for: $0.at) }) }
        return LookBack.pattern(moods: LookBack.moods(notes).filter { $0.key >= since && $0.key <= .now }, candidates: [
            ("Usually better on days you work out", days(.workout)), ("Usually better on days you get out and move", days(.activity)),
            ("Usually better after 7 hours of sleep", Set(self.days(.sleep, health: health).filter { $0.value >= 7 }.keys)),
            ("Usually better on days you read", days(.book)),
        ])
    }
}
