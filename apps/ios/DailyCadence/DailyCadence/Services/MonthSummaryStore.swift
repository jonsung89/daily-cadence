import Foundation
import Observation
import OSLog

/// In-memory cache of per-day note-type presence, keyed by month —
/// feeds the Calendar tab's pigment dots. Backed by
/// `NotesRepository.fetchMonthTypeSummary`.
///
/// **Freshness model: stale-while-revalidate.** Every `load` refetches
/// the month but keeps showing the cached copy until fresh data lands —
/// the calendar can't go permanently stale after timeline edits without
/// any cross-store invalidation wiring. Prefetch of adjacent months
/// (`prefetch`) fills the cache only when missing, so swipes render
/// instantly without doubling network chatter.
@Observable
@MainActor
final class MonthSummaryStore {
    static let shared = MonthSummaryStore()

    /// `[monthStart: [dayStart: types-present]]`
    private(set) var byMonth: [Date: [Date: Set<NoteType>]] = [:]

    /// The same, worked out from the offline copy for months that couldn't be
    /// fetched. Kept apart so those are still tried again.
    private var offline: [Date: [Date: Set<NoteType>]] = [:]

    /// Months with a fetch currently in flight (dedupes concurrent
    /// loads; also drives the calendar's thin loading bar).
    private(set) var loadingMonths: Set<Date> = []

    private(set) var lastError: String?

    private let repository: NotesRepository
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "MonthSummaryStore")

    /// Optional-with-fallback instead of a `.shared` default argument —
    /// default-arg thunks evaluate nonisolated and trip the Swift 6
    /// isolation checks; the (MainActor) init body resolves cleanly.
    init(repository: NotesRepository? = nil) {
        self.repository = repository ?? .shared
    }

    func resetForUserChange() {
        byMonth = [:]
        offline = [:]
        loadingMonths = []
        lastError = nil
        log.info("Reset for user change")
    }

    func types(for day: Date) -> Set<NoteType> {
        let cal = Calendar.current
        let month = MonthGridModel.monthStart(containing: day, calendar: cal)
        let types = (byMonth[month] ?? offline[month])?[cal.startOfDay(for: day)] ?? []
        return Set(types.map(NoteTypeStore.shared.current))
    }

    func isLoading(month: Date) -> Bool {
        loadingMonths.contains(MonthGridModel.monthStart(containing: month, calendar: .current))
    }

    /// Refetches the month (stale-while-revalidate). Concurrent calls
    /// for the same month collapse into one fetch.
    func load(userId: UUID, month: Date) async {
        let key = MonthGridModel.monthStart(containing: month, calendar: .current)
        guard !loadingMonths.contains(key) else { return }
        loadingMonths.insert(key)
        defer { loadingMonths.remove(key) }
        do {
            let fresh = try await repository.fetchMonthTypeSummary(userId: userId, month: key)
            byMonth[key] = fresh
            lastError = nil
        } catch is CancellationError {
            log.debug("Month load cancelled for \(key)")
        } catch {
            lastError = error.localizedDescription
            log.error("Month load failed for \(key): \(error.localizedDescription)")
            if let month = Calendar.current.dateInterval(of: .month, for: key) {
                offline[key] = LibraryStore.shared.notes(in: month).reduce(into: [:]) { days, note in
                    guard let date = note.occurredAt else { return }
                    days[Calendar.current.startOfDay(for: date), default: []].insert(note.type)
                }
            }
        }
    }

    /// Cache-fill only — skips months already loaded or loading. Used
    /// for the ±1 month warmup around the displayed month.
    func prefetch(userId: UUID, month: Date) async {
        let key = MonthGridModel.monthStart(containing: month, calendar: .current)
        guard byMonth[key] == nil, !loadingMonths.contains(key) else { return }
        await load(userId: userId, month: key)
    }
}
