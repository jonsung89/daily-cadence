import Foundation
import Observation
import OSLog

/// What Progress looks back on: a narrow copy of the last year of notes,
/// plus Health. Kept on the phone so the screen opens at once and works
/// without a connection.
@Observable
@MainActor
final class ProgressStore {
    static let shared = ProgressStore(root: defaultRoot)

    private struct Saved: Codable {
        /// When each note of the last year was, and its type.
        var marks: [Mark] = []
        /// Moods, nights and books since the start of last year.
        var notes: [LookBackNote] = []
    }

    struct Mark: Codable, Hashable {
        var at: Date
        var type: NoteType
    }

    private(set) var marks: [Mark] = []
    private(set) var notes: [LookBackNote] = []
    private(set) var hasLoaded = false
    private(set) var loadFailed = false
    /// History of the exercises looked at so far.
    private(set) var history: [UUID: [WorkoutSetSample]] = [:]
    /// Exercises whose history couldn't be fetched.
    private(set) var failedHistory: Set<UUID> = []
    /// Goes up whenever it's worth asking for a history again.
    private(set) var historyAttempt = 0

    @ObservationIgnored private var userId: UUID?
    @ObservationIgnored private var isStale = true
    @ObservationIgnored private var loadedAt = Date.distantPast
    @ObservationIgnored private var isLoading = false
    /// Goes up with every sign-out, so work for the last user can't hold up
    /// the next.
    @ObservationIgnored private var session = 0
    private let root: URL?
    /// The marks since the first date and the notes since the second.
    private let fetch: (UUID, Date, Date) async throws -> ([Mark], [LookBackNote])
    private let fetchHistory: (UUID, UUID) async throws -> [WorkoutSetSample]
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "ProgressStore")

    init(
        root: URL?, fetchHistory: ((UUID, UUID) async throws -> [WorkoutSetSample])? = nil,
        fetch: ((UUID, Date, Date) async throws -> ([Mark], [LookBackNote]))? = nil
    ) {
        self.root = root
        self.fetchHistory = fetchHistory ?? { try await ExerciseRepository.shared.fetchHistory(exerciseId: $0, userId: $1) }
        self.fetch = fetch ?? { try await Self.fetchNotes(userId: $0, yearAgo: $1, lastYear: $2) }
    }

    private static func fetchNotes(userId: UUID, yearAgo: Date, lastYear: Date) async throws -> ([Mark], [LookBackNote]) {
        async let marks = NotesRepository.shared.fetchMarks(userId: userId, since: yearAgo)
        async let notes = NotesRepository.shared.fetchLookBack(userId: userId, types: [.mood, .sleep, .book], since: lastYear)
        return try await (marks, notes)
    }

    private static var defaultRoot: URL? {
        guard !DevFlags.isUnitTesting else { return nil }
        return URL.applicationSupportDirectory.appending(path: "Progress", directoryHint: .isDirectory)
    }

    /// A saved or deleted note changes what's here.
    func markStale() { isStale = true }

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
        isStale = false
        do {
            let (marks, notes) = try await fetch(userId, yearAgo, lastYear)
            let saved = Saved(marks: marks, notes: notes)
            guard self.session == session else { return }
            (self.marks, self.notes) = (saved.marks, saved.notes)
            (hasLoaded, loadFailed, loadedAt) = (true, false, .now)
            (history, failedHistory) = ([:], [])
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

    func retryHistory(of exerciseId: UUID) {
        failedHistory.remove(exerciseId)
        historyAttempt += 1
    }

    private func open(for userId: UUID) {
        guard self.userId != userId else { return }
        resetForUserChange()
        self.userId = userId
        // Asked for before it was clear whose it is.
        historyAttempt += 1
        if let file = file(for: userId), let data = try? Data(contentsOf: file), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            (marks, notes, hasLoaded) = (saved.marks, saved.notes, true)
        }
    }

    func resetForUserChange() {
        session += 1
        isLoading = false
        (marks, notes, history, failedHistory) = ([], [], [:], [])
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
