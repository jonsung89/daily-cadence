import Foundation
import Network
import Observation
import OSLog
import Supabase
import SwiftUI
import UIKit

/// In-memory store for the user's notes.
///
/// Phase F.0.2 wires this to `NotesRepository`. On launch, after `AuthStore`
/// finishes its bootstrap, `load(userId:)` fetches the user's persisted
/// notes from Supabase and populates the list.
///
/// **Mutations stay synchronous to callers.** `add`, `update`, `delete` and
/// the status changes update the in-memory days at once, record the change in
/// `NoteOutbox` (on disk, so it survives the app being closed), and send it
/// from there. Nothing the user wrote is dropped when a save fails: the note
/// stays on screen, `unsavedNoteIds` lists it, and the change is retried when
/// the app returns to the foreground, the network comes back, or the user
/// asks.
///
/// **One save at a time per note.** `sync(_:)` sends a note's changes in
/// order and picks up edits made while it was busy, so an edit during a video
/// upload can't overtake the insert it depends on.
///
/// **Seed behavior:** at runtime, `notes` starts empty and is populated by
/// `load(userId:)`. Showing fake mock notes for the brief window before
/// `load` returns would flash other people's content into a fresh user's
/// timeline. SwiftUI Previews are detected via the
/// `XCODE_RUNNING_FOR_PREVIEWS` environment variable and seed
/// `MockNotes.today` so the preview canvas keeps rendering content for
/// layout iteration. (Component-level previews — `NoteCard`, `KeepGrid`,
/// `TimelineItem` — pass mock data in directly and are unaffected.)
///
/// Singleton pattern matches `ThemeStore` so views can read
/// `TimelineStore.shared.notes` and the Observation framework picks up the
/// dependency automatically.
@Observable
final class TimelineStore {
    static let shared = TimelineStore()

    /// Notes for the currently-`selectedDate`, in chronological order.
    private(set) var notes: [MockNote]

    /// The local-calendar day the timeline is currently showing. Defaults
    /// to today; changed via `selectDate(_:)` / `goToPreviousDay()` / etc.
    /// Always normalized to `Calendar.current.startOfDay(for:)` so reads
    /// in views compare cleanly across re-renders.
    private(set) var selectedDate: Date = DevFlags.today ?? Calendar.current.startOfDay(for: .now)

    /// Phase F.1.2.midnight — observable source of truth for "what is
    /// today's local-calendar day." Views that ask "is X today?" read
    /// this and compare instead of calling `Calendar.current.isDateInToday(_:)`
    /// directly — the latter reads `Date()` each invocation but isn't
    /// observed, so views go stale at midnight. This is observed via
    /// the `@Observable` macro on the class, so reading it inside a
    /// view's `body` registers the dependency and triggers a re-render
    /// when `refreshCurrentDay()` advances it.
    ///
    /// **Update sources** (subscribed in `init`):
    /// - `UIApplication.significantTimeChangeNotification` — iOS posts
    ///   this at midnight, on time-zone change, on DST shift, and on
    ///   manual clock changes. Same notification Apple's own date-aware
    ///   apps (Calendar, Reminders, Stocks) consume. Fires while the app
    ///   is foreground; queued and delivered at next foreground
    ///   transition when the app is suspended.
    /// - `RootView` calls `refreshCurrentDay()` on `scenePhase == .active`
    ///   to belt-and-suspender the suspended-across-midnight case.
    ///
    /// `selectedDate` moves along only when it was on today. Someone who left
    /// the app on Today overnight expects this morning's note to land on this
    /// morning; someone reading last Tuesday stays there.
    private(set) var currentDay: Date = DevFlags.today ?? Calendar.current.startOfDay(for: .now)

    /// `true` once a load has completed for the **current** `selectedDate`.
    /// Reset to `false` on every `selectDate(_:)` so the skeleton shows
    /// briefly on day-switches (matches the cold-launch loading UX).
    private(set) var hasLoaded = false

    /// `true` when the last fetch for the current day failed, so the screen
    /// can say so instead of claiming the day is empty.
    private(set) var loadFailed = false
    /// Goes up when a day loads after it had failed. What else couldn't load
    /// at the time (week strip, day marks, nearby days) follows this to try
    /// again.
    private(set) var recoveries = 0

    /// Notes with a change that couldn't be sent. Safe on this device; the
    /// timeline shows a banner with a retry while this isn't empty.
    private(set) var unsavedNoteIds: Set<UUID> = []

    /// Something the user should know about their last action, with a way to
    /// act on it. Shown as a brief toast.
    var notice: Notice?

    enum Notice: Equatable {
        /// A new goal, which shows on Goals and not here.
        case goalAdded(Goal)
        /// The note belongs to a different day than the one on screen.
        case savedToOtherDay(Date)
        case deleted(MockNote)
    }

    /// Technical detail of the last failure, for diagnostics.
    private(set) var lastError: String?

    /// Phase F.1.2.daycache — in-memory cache of previously-loaded days
    /// keyed by `startOfDay`. Hydrating from this on `selectDate` skips
    /// the empty-flash that used to appear when navigating between days
    /// (clear → fetch → render). Pattern: stale-while-cached. Mutations
    /// (`add` / `update` / `delete`) mirror into this map so it stays
    /// consistent with the live `notes` array. Cleared via
    /// `clearDayCache()` when a new user signs in (called from
    /// `AuthStore` — when real auth ships; today's anon-only flow never
    /// hits user-change).
    ///
    /// **Not observed.** Plain dict, not `@Observable`-projected — the
    /// observable surface stays `notes` (the currently-shown day). The
    /// cache is internal plumbing.
    ///
    /// **No TTL** for Phase 1: in-session navigations always read from
    /// cache when present, so a user looking at yesterday won't see
    /// changes made by another device until they sign out + back in.
    /// Acceptable until pull-to-refresh / realtime sync ship — both
    /// will provide explicit invalidation hooks.
    /// Phase F.1.2.pageflip — bumped from `private` to `private(set)`
    /// so the timeline's paged `TabView` can read each adjacent day's
    /// notes per page. `@Observable` tracks reads, so a page that
    /// reads `notesByDay[itsDay]` re-renders when that key mutates.
    private(set) var notesByDay: [Date: [MockNote]] = [:]

    /// Days the server has answered for since launch. A day in `notesByDay`
    /// may hold only what was added here.
    @ObservationIgnored private var fetchedDays: Set<Date> = []

    /// Notes `sync(_:)` is working on right now.
    @ObservationIgnored private var syncingIds: Set<UUID> = []

    /// Changes the server confirmed recently, and when. A fetch that started
    /// before then may still return the old version, so it gets the same
    /// treatment as an unsent change.
    @ObservationIgnored private var settled: [UUID: (at: Date, change: PendingNoteChange)] = [:]

    private let outbox: NoteOutbox
    private let currentUserId: () -> UUID?
    private let repository: NotesRepository
    private let library: LibraryStore
    private let noteTypes: NoteTypeStore
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "TimelineStore")
    @ObservationIgnored private var network: NWPathMonitor?

    init(
        initialNotes: [MockNote]? = nil,
        repository: NotesRepository = .shared,
        outbox: NoteOutbox? = nil,
        library: LibraryStore = .shared,
        noteTypes: NoteTypeStore? = nil,
        currentUserId: @escaping () -> UUID? = { AuthStore.shared.currentUserId }
    ) {
        // Production launches start empty so a fresh anon user doesn't see
        // mock-seed flash. Previews seed `MockNotes.today` so the canvas
        // renders content for layout work.
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        self.notes = initialNotes ?? (isPreview ? MockNotes.today : [])
        self.repository = repository
        self.library = library
        self.noteTypes = noteTypes ?? .shared
        self.outbox = outbox ?? NoteOutbox(root: isPreview ? nil : NoteOutbox.defaultRoot)
        self.currentUserId = currentUserId

        // Phase F.1.2.midnight — system-driven day rollover. Singleton
        // lives forever, so we never need to remove this observer (no
        // deinit ever runs). Closure-based `addObserver` keeps the
        // handler off the SwiftUI view layer where it belongs.
        NotificationCenter.default.addObserver(
            forName: UIApplication.significantTimeChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshCurrentDay()
            // Reminders v1 — midnight rollover may shift the time-horizon
            // bucket for an upcoming reminder; refresh the OS pending set.
            Task { await LocalReminderScheduler.shared.refreshAll() }
        }

        if !isPreview, !DevFlags.isUnitTesting { startWatchingNetwork() }
    }

    /// Sends what's waiting, and reloads a day that failed, as soon as the
    /// network is back.
    private func startWatchingNetwork() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in self?.retry() }
        }
        monitor.start(queue: .global(qos: .utility))
        network = monitor
    }

    /// Sends anything unsent and reloads the day if its last load failed.
    /// Runs when the network returns, when the app comes to the foreground,
    /// and from "Try again".
    func retry() {
        guard let userId = currentUserId() else { return }
        Task { await ExerciseStore.shared.sendUnsent() }
        Task { await noteTypes.retry() }
        Task { await VisionBoardStore.shared.retry() }
        Task {
            async let challenges: Void = ChallengeStore.shared.refreshIfNeeded()
            await GoalStore.shared.retry()
            await challenges
            await IslandStore.shared.retry()
        }
        if loadFailed {
            Task { await load(userId: userId) }
        } else {
            retryUnsaved()
        }
    }

    /// Idempotent — compares the stored `currentDay` to the system's
    /// real-now day; no-ops when they match, animates the rollover when
    /// they don't. Safe to call from any code path that suspects the
    /// day might have shifted: the system midnight notification, app
    /// foreground transitions, manual time-zone changes. Wrapping the
    /// write in `withAnimation` lets every observer (date header, Today
    /// pill, week strip) crossfade / slide rather than snap.
    func refreshCurrentDay() {
        let actualDay = DevFlags.today ?? Calendar.current.startOfDay(for: .now)
        guard actualDay != currentDay else { return }
        log.info("currentDay rollover: \(self.currentDay) → \(actualDay)")
        let wasOnToday = selectedDate == currentDay
        withAnimation(.smooth(duration: 0.5)) {
            currentDay = actualDay
            if wasOnToday { selectDate(actualDay) }
        }
    }

    // MARK: - Day navigation

    /// Switches the timeline to a different local-calendar day. Phase
    /// F.1.2.daycache — if we've already loaded this day in this
    /// session, hydrate from `notesByDay` immediately so the empty
    /// state doesn't flash. **`hasLoaded` stays false** so the
    /// background refetch still fires (the cache is an initial-render
    /// hint, not a fetch-skip); the resulting `load()` does a surgical
    /// merge against the hydrated notes so unchanged items don't churn.
    /// Cache miss falls back to the original behavior (empty + fetch +
    /// empty state shown until fetch returns).
    func selectDate(_ date: Date) {
        let normalized = Calendar.current.startOfDay(for: date)
        guard normalized != selectedDate else { return }
        log.info("selectDate: \(self.selectedDate) → \(normalized)")
        selectedDate = normalized
        if let cached = notesByDay[normalized] {
            notes = cached
        } else {
            notes = []
        }
        hasLoaded = false
        loadFailed = false
        lastError = nil
    }

    /// Phase F.1.2.daycache — drops every cached day. Used internally
    /// by `resetForUserChange()` and exposed for tests.
    func clearDayCache() {
        notesByDay.removeAll()
        log.info("Cleared day cache")
    }

    /// Wipe ALL user-scoped state — current notes, per-day cache, load
    /// flag, last error. Called from `RootView` when
    /// `AuthStore.currentUserId` changes (sign-out → sign-in as a
    /// different user, or any transition through nil). Without this,
    /// user A's notes persist in the singleton's `notes` array and the
    /// `hasLoaded` gate keeps the `.task(id:)` re-fetch from running,
    /// so user B briefly sees A's data on the Today tab until they
    /// navigate days.
    func resetForUserChange() {
        notes = []
        notesByDay.removeAll()
        fetchedDays.removeAll()
        outbox.close()
        settled.removeAll()
        unsavedNoteIds.removeAll()
        notice = nil
        hasLoaded = false
        loadFailed = false
        lastError = nil
        log.info("Reset for user change")
    }

    /// Deletes a user's unsent notes from this device, for good. Account
    /// deletion only.
    func eraseUnsent(userId: UUID) {
        outbox.erase(userId: userId)
        unsavedNoteIds.removeAll()
    }

    /// Convenience: jumps to today. Used by the "Today" pill that appears
    /// when viewing a non-today date.
    func goToToday() {
        selectDate(.now)
    }

    /// Convenience: shifts `selectedDate` by `days` (negative = past).
    /// Header chevrons + swipe gestures call this with `-1` / `+1`.
    func shiftSelectedDate(byDays days: Int) {
        guard let next = Calendar.current.date(byAdding: .day, value: days, to: selectedDate)
        else { return }
        selectDate(next)
    }

    /// `true` when `selectedDate` is today's local-calendar day. Drives the
    /// "Today" pill's visibility.
    ///
    /// Phase F.1.2.midnight — compares against the observed `currentDay`
    /// instead of `Calendar.current.isDateInToday(selectedDate)`. The
    /// latter reads `Date()` each call but isn't observed, so the pill's
    /// visibility wouldn't update at midnight. With this comparison,
    /// every observer of `currentDay` re-evaluates `isViewingToday`
    /// when midnight rolls over.
    var isViewingToday: Bool {
        selectedDate == currentDay
    }

    // MARK: - Multi-day reads (paged timeline)

    /// Searches the in-memory loaded-day cache for a note by id.
    /// Returns `nil` if the note isn't currently loaded — prefetch
    /// covers the selected day ± ~7 days, so notes scheduled further
    /// out won't be found. Used by `RootView`'s notification-tap
    /// router to find the day to switch to. Future v1.x: fall back
    /// to a server fetch when the note isn't in cache.
    func findLoadedNote(by noteId: UUID) -> MockNote? {
        if let match = notes.first(where: { $0.id == noteId }) { return match }
        for (_, dayNotes) in notesByDay {
            if let match = dayNotes.first(where: { $0.id == noteId }) {
                return match
            }
        }
        return library.note(noteId)
    }

    /// Phase F.1.2.pageflip — read accessor for any day's notes,
    /// reading from the `notesByDay` cache. Returns `[]` for days
    /// not yet loaded. The paged `TabView` in `TimelineScreen`
    /// reads via this so each page renders its own day's content
    /// from the same store. For `selectedDate` specifically the
    /// caller should still read `notes` (which the mutation
    /// helpers keep in lock-step with `notesByDay[selectedDate]`).
    func notes(for day: Date) -> [MockNote] {
        let key = Calendar.current.startOfDay(for: day)
        return notesByDay[key] ?? []
    }

    /// A day's notes, or `nil` while the server hasn't answered for it, when
    /// an empty list wouldn't mean there are none.
    func knownNotes(for day: Date) -> [MockNote]? {
        let key = Calendar.current.startOfDay(for: day)
        return fetchedDays.contains(key) ? loadedNotes(for: key) : nil
    }

    /// Phase F.1.2.pageflip — fills `notesByDay[day]` from the
    /// server without touching `selectedDate` / `notes` / `hasLoaded`.
    /// Used by `RootView` to warm the cache for ±N days adjacent
    /// to the selection so the paged timeline doesn't show empty
    /// state while a day's notes load mid-swipe. Skips the network
    /// round-trip when the day is already cached. Failures are
    /// silent — prefetch is best-effort, the next on-demand load
    /// will surface any real error.
    func prefetch(userId: UUID, day: Date) async {
        let key = Calendar.current.startOfDay(for: day)
        // Someone else may have signed in since this was asked for.
        guard notesByDay[key] == nil, currentUserId() == userId else { return }
        do {
            outbox.open(for: userId)
            let started = Date.now
            let fetched = try await repository.fetchForDay(userId: userId, day: key)
            // Loaded or edited by something else in the meantime.
            guard notesByDay[key] == nil, currentUserId() == userId else { return }
            notesByDay[key] = withLocalChanges(fetched, day: key, fetchedAt: started)
            fetchedDays.insert(key)
            PinStore.shared.adopt(notesByDay[key] ?? [])
            log.debug("Prefetched \(fetched.count) notes for day=\(key)")
        } catch is CancellationError {
            log.debug("prefetch cancelled day=\(key)")
        } catch {
            log.debug("prefetch failed day=\(key): \(error.localizedDescription)")
        }
    }

    // MARK: - Live load

    func openOutbox(for userId: UUID) { outbox.open(for: userId) }

    /// Fetches the current day and merges it with any changes that haven't
    /// been sent yet. Safe to call repeatedly.
    func load(userId: UUID) async {
        openOutbox(for: userId)
        retryUnsaved()
        let day = selectedDate
        let started = Date.now
        // Notes that only exist on this device don't need the network.
        mergeFetched(withLocalChanges(notes, day: day, fetchedAt: started))
        do {
            let fetched = try await repository.fetchForDay(userId: userId, day: day)
            guard currentUserId() == userId else { return }
            let merged = withLocalChanges(fetched, day: day, fetchedAt: started)
            PinStore.shared.adopt(merged)
            // The user could have switched days while the fetch was in
            // flight; then this only warms the cache for `day`.
            if day == selectedDate {
                mergeFetched(merged)
                hasLoaded = true
                if loadFailed { recoveries += 1 }
                loadFailed = false
                lastError = nil
            }
            notesByDay[day] = merged
            fetchedDays.insert(day)
            log.info("Loaded \(fetched.count) notes for user \(userId) day=\(day)")
            Task { await noteTypes.lookUp(merged.map(\.type)) }
        } catch where Self.isCancellation(error) {
            // SwiftUI's `.task(id:)` cancels the prior task when its id
            // changes; the next cycle retries.
            log.debug("load cancelled")
        } catch {
            guard currentUserId() == userId, day == selectedDate else { return }
            // What's on screen stays, including anything waiting to be sent.
            // A day not seen since launch comes from the copy on disk.
            library.openOfflineCopy(userId: userId, timeline: self)
            if !fetchedDays.contains(day), let end = Calendar.current.date(byAdding: .day, value: 1, to: day) {
                let shown = Set(notes.map(\.id))
                let saved = library.notes(in: DateInterval(start: day, end: end))
                    .filter { !shown.contains($0.id) }
                PinStore.shared.adopt(saved)
                mergeFetched(Self.sorted(notes + saved))
            }
            loadFailed = true
            lastError = error.localizedDescription
            log.error("load failed: \(error.localizedDescription)")
        }
    }

    /// Drops cached days and fetches the current one again. For pull to
    /// refresh, and for changes made behind the store's back (Health import).
    func reload(userId: UUID) async {
        notesByDay = notesByDay.filter { $0.key == selectedDate }
        await load(userId: userId)
        await noteTypes.load(userId: userId)
        await WeekStripStore.shared.load(userId: userId, day: selectedDate, force: true)
    }

    // MARK: - Mutations (sync surface, async persist)

    /// Shows a new note on its day and saves it in the background.
    /// `goals` are the ones the user turned on or off for it.
    func add(_ note: MockNote, goals: [UUID: Bool] = [:]) {
        let note = noteTypes.current(ExerciseStore.shared.withCurrentIds(note))
        show(note)
        lastAddedNoteId = note.id
        log.info("Added note locally: type=\(note.type.rawValue)")
        record(note.id) {
            $0.note = note
            $0.needsInsert = true
        }
        GoalStore.shared.noteSaved(note, choices: goals)
        ChallengeStore.shared.noteSaved(note)
        ProgressStore.shared.noteChanged(on: [note.occurredAt])
        announceIfElsewhere(note)
    }

    /// The note most recently added on this phone.
    private(set) var lastAddedNoteId: UUID?

    /// Replaces a note with `updated`, moving it to another day if its date
    /// changed. Works for any note, whichever day is on screen.
    /// `original` is what it was before, for a note that may not be loaded.
    func update(_ updated: MockNote, replacing original: MockNote? = nil, goals: [UUID: Bool] = [:]) {
        var updated = noteTypes.current(ExerciseStore.shared.withCurrentIds(updated))
        guard !outbox.isClosed else {
            // An editor saving as a forced sign-out closes it. Keep the text
            // for its owner, but show it to nobody.
            return outbox.update(updated.id) { $0.note = updated }
        }
        let previous = original ?? findLoadedNote(by: updated.id)
        // Its place was among the other day's cards.
        let losesPosition = previous?.position != nil && previous.flatMap(day(of:)) != day(of: updated)
        if losesPosition { updated.position = nil }
        show(updated)
        log.info("Updated note locally: id=\(updated.id) type=\(updated.type.rawValue)")
        record(updated.id) { change in
            change.note = updated
            change.insertOnlyIfMissing = false
            // The status columns are written separately from content, so a
            // resolution the editor cleared has to be sent as its own change.
            if previous?.completedAt != updated.completedAt {
                change.status.completedAt = NoteStatusChange.Value(updated.completedAt)
            }
            if previous?.cancelledAt != updated.cancelledAt {
                change.status.cancelledAt = NoteStatusChange.Value(updated.cancelledAt)
            }
            if losesPosition { change.status.position = .clear }
        }
        GoalStore.shared.noteSaved(updated, replacing: previous, choices: goals)
        ChallengeStore.shared.noteSaved(updated, replacing: previous)
        ProgressStore.shared.noteChanged(on: [previous?.occurredAt, updated.occurredAt])
        if previous.flatMap(day(of:)) != day(of: updated) { announceIfElsewhere(updated) }
    }

    func toggleChecklistItem(noteId: UUID, itemId: UUID) {
        let pending = outbox.changes[noteId]
        guard pending?.isDeletion != true,
              var note = findLoadedNote(by: noteId) ?? pending?.applied(to: nil),
              var checklist = note.details?.checklist,
              let index = checklist.firstIndex(where: { $0.id == itemId }) else { return }
        checklist[index].isDone.toggle()
        note.details?.checklist = checklist
        update(note)
    }

    /// Checks or unchecks a line of the note's text.
    func toggleCheck(noteId: UUID, block: UUID, line: Int) {
        let pending = outbox.changes[noteId]
        guard pending?.isDeletion != true,
              var note = findLoadedNote(by: noteId) ?? pending?.applied(to: nil),
              case .text(let title, var body) = note.content,
              let index = body.firstIndex(where: { $0.id == block }), var text = body[index].text else { return }
        text.toggleCheck(line: line)
        body[index].kind = .paragraph(text)
        note.content = .text(title: title, body: body)
        update(note)
    }

    /// An exercise added here turned out to be on the server already, under
    /// another id. Moves its logged sets over, or its chart would miss them.
    func relinkExercise(from old: UUID, to new: UUID) {
        var logged: [UUID: MockNote] = [:]
        // Later ones win: what's unsent is the newest.
        let known = library.entries.map(\.note) + notesByDay.values.flatMap { $0 } + unsentNotes
        for note in known where note.workoutEntries.contains(where: { $0.exerciseId == old }) {
            logged[note.id] = note
        }
        for note in logged.values where outbox.changes[note.id]?.isDeletion != true {
            var updated = note
            for index in updated.workoutEntries.indices where updated.workoutEntries[index].exerciseId == old {
                updated.workoutEntries[index].exerciseId = new
            }
            update(updated, replacing: note)
        }
    }

    /// Gives every note of a type that was removed another one. The server
    /// changes its own copies, so only unsent notes are sent again.
    func moveNotes(from old: NoteType, to new: NoteType) {
        func moved(_ list: [MockNote]) -> [MockNote] {
            list.map { note in
                guard note.type == old else { return note }
                var note = note
                note.type = new
                return note
            }
        }
        for day in Set(notesByDay.keys).union([selectedDate]) {
            if let list = loadedNotes(for: day) { setNotes(moved(list), for: day) }
        }
        library.moveNotes(from: old, to: new)
        for (id, entry) in settled where entry.change.note?.type == old { settled[id]?.change.note?.type = new }
        for (id, change) in outbox.changes where change.note?.type == old { record(id) { $0.note?.type = new } }
    }

    /// Saves the caption and time of a photo or video note.
    func updateMediaDetails(noteId: UUID, caption: String?, occurredAt: Date) {
        guard var note = findLoadedNote(by: noteId), let media = note.mediaPayload else { return }
        note.occurredAt = occurredAt
        note.content = .media(MediaPayload(
            kind: media.kind,
            data: media.data,
            posterData: media.posterData,
            thumbnailData: media.thumbnailData,
            aspectRatio: media.aspectRatio,
            caption: caption,
            capturedAt: media.capturedAt,
            ref: media.ref,
            posterRef: media.posterRef,
            thumbnailRef: media.thumbnailRef
        ))
        update(note)
    }

    /// The note with the parts Library leaves out. Offline it comes back as
    /// it is; saving it then leaves those parts alone on the server.
    func completeNote(_ note: MockNote) async -> MockNote {
        let latest = findLoadedNote(by: note.id) ?? note
        guard latest.unreadColumns.contains(.background), outbox.changes[note.id] == nil else { return latest }
        return (try? await repository.fetchNote(id: note.id)) ?? latest
    }

    /// Takes the note off the timeline and moves it to Recently Deleted.
    /// `notice` offers an undo.
    func delete(noteId: UUID) {
        guard let removed = findLoadedNote(by: noteId) else { return }
        hide(noteId)
        PinStore.shared.forget(noteId)
        log.info("Deleted note locally: type=\(removed.type.rawValue)")
        // While it's being sent, an insert is on its way even if it hasn't
        // been marked as attempted: the upload before it can take a while.
        if let change = outbox.changes[noteId], change.needsInsert, !change.insertAttempted,
           !syncingIds.contains(noteId) {
            // Never left this device; there's nothing to delete elsewhere.
            outbox.remove(noteId)
            unsavedNoteIds.remove(noteId)
            library.remove(noteId)
        } else {
            record(noteId) { $0.status.merge(.deleted(true)) }
        }
        Task { await LocalReminderScheduler.shared.cancel(noteId: noteId) }
        GoalStore.shared.noteRemoved(removed)
        ChallengeStore.shared.noteRemoved(removed)
        ProgressStore.shared.noteChanged(on: [removed.occurredAt])
        notice = .deleted(removed)
    }

    /// Moves a card the Health import made to Recently Deleted, without the
    /// undo toast: its workout is on another note now. It may be on a day
    /// that isn't loaded.
    func removeImport(_ card: MockNote) {
        hide(card.id)
        PinStore.shared.forget(card.id)
        record(card.id) { $0.status.merge(.deleted(true)) }
        GoalStore.shared.noteRemoved(card)
        ChallengeStore.shared.noteRemoved(card)
        ProgressStore.shared.noteChanged(on: [card.occurredAt])
    }

    /// Brings a deleted note back, from the undo toast or Recently Deleted.
    func restore(_ note: MockNote, keepingServerCopy: Bool = false) {
        notice = nil
        var note = noteTypes.current(note)
        // The day's order was reset while this one was away.
        let others = loadedNotes(for: day(of: note) ?? selectedDate) ?? []
        if !others.isEmpty, others.allSatisfy({ $0.position == nil }) { note.position = nil }
        show(note)
        PinStore.shared.adopt([note])
        record(note.id) { change in
            // Sent whole: a note deleted before its first save has no row to
            // restore. `insert` updates the row when there is one.
            change.note = note
            change.needsInsert = true
            change.insertOnlyIfMissing = keepingServerCopy
            change.status.merge(.deleted(false))
            change.status.merge(.positioned(note.position))
        }
        GoalStore.shared.noteSaved(note)
        ChallengeStore.shared.noteSaved(note)
        ProgressStore.shared.noteChanged(on: [note.occurredAt])
        announceIfElsewhere(note)
    }

    /// Deletes notes in Recently Deleted for good, with their photos and
    /// videos. Throws if the server can't be reached; what it had already
    /// deleted by then stays deleted.
    func deleteForever(_ noteIds: [UUID], userId: UUID) async throws {
        // A note restored on this device may not have reached the server yet.
        let ids = noteIds.filter { outbox.changes[$0]?.isDeletion ?? true }
        let unsent = unsentNotes
        // Its own task, so leaving the screen or changing day can't stop it
        // between a note and its photos.
        try await Task { [repository] in
            try await repository.deleteForever(ids, userId: userId, keepingFilesOf: unsent)
        }.value
    }

    /// Empties out what was deleted more than 30 days ago, once a day.
    ///
    /// The count starts at the first run of a version that does this. Until
    /// then nothing said deleted notes would go away, so older ones get their
    /// 30 days from that moment.
    func emptyOldDeletedNotes(userId: UUID, defaults: UserDefaults = .standard, now: Date = .now) async {
        let startKey = "deletedNotes.countingSince", lastKey = "deletedNotes.lastEmptied.\(userId.uuidString)"
        let period: TimeInterval = Double(Self.daysDeletedNotesAreKept) * 86_400
        guard let start = defaults.object(forKey: startKey) as? Date else {
            return defaults.set(now, forKey: startKey)
        }
        guard now >= start + period else { return }
        if let last = defaults.object(forKey: lastKey) as? Date, now < last + 86_400 { return }
        do {
            // The iPhone's own date can be set wrong. The server's can't.
            let today = min(now, try await repository.serverDate())
            let ids = try await repository.fetchDeletedIds(userId: userId, before: today - period)
            if !ids.isEmpty { try await deleteForever(ids, userId: userId) }
            defaults.set(now, forKey: lastKey)
        } catch {
            log.error("Couldn't empty old deleted notes: \(error.localizedDescription)")
        }
    }

    static let daysDeletedNotesAreKept = 30

    /// Notes the server doesn't have yet. They may use a photo that also
    /// belongs to a deleted one: repeats of a reminder share theirs.
    private var unsentNotes: [MockNote] { outbox.changes.values.compactMap(\.note) }

    func togglePin(_ noteId: UUID) {
        let isPinned = PinStore.shared.togglePin(noteId)
        changeStatus(noteId, .pinned(isPinned))
    }

    // MARK: Card order

    /// Puts a card in another's slot on the Cards layout of the day on
    /// screen. Call it when the drag ends: every call is saved.
    func moveCard(_ noteId: UUID, onto targetId: UUID) {
        // Pinned notes count too, so one unpinned later has a place.
        for (id, position) in CardOrder.move(noteId, onto: targetId, in: notes) {
            changeStatus(id, .positioned(position))
        }
    }

    /// Puts the cards of the day on screen back in order of time.
    func resetCardOrder() {
        for note in notes where note.position != nil { changeStatus(note.id, .positioned(nil)) }
    }

    // MARK: Reminder resolution

    /// Marks a reminder done. A repeating one also gets its next occurrence:
    /// a new note, linked back through `recurredFromId`, so each visit or
    /// anniversary keeps its own photos and text.
    func markCompleted(noteId: UUID) {
        guard let original = findLoadedNote(by: noteId) else { return }
        changeStatus(noteId, .completed())
        if let done = findLoadedNote(by: noteId) {
            GoalStore.shared.noteSaved(done)
            ChallengeStore.shared.noteSaved(done)
        }
        Task { await LocalReminderScheduler.shared.cancel(noteId: noteId) }

        // `nextOccurrence` always gives the same id for the same note, so
        // done → undo → done finds the first one instead of adding another.
        guard let next = original.nextOccurrence(),
              findLoadedNote(by: next.id) == nil,
              outbox.changes[next.id]?.isDeletion ?? true
        else { return }
        show(next)
        record(next.id) {
            if $0.note == nil {
                $0.note = next
                $0.needsInsert = true
                $0.insertOnlyIfMissing = true
            }
            // Deleted after an undo, that row still has this id. Bring it
            // back, or the series would end here without a word.
            $0.status.merge(.deleted(false))
        }
    }

    /// Marks a reminder as "didn't happen". It won't fire.
    func markCancelled(noteId: UUID) {
        changeStatus(noteId, .cancelled())
        if let cancelled = findLoadedNote(by: noteId) {
            GoalStore.shared.noteRemoved(cancelled)
            ChallengeStore.shared.noteRemoved(cancelled)
        }
        Task { await LocalReminderScheduler.shared.cancel(noteId: noteId) }
    }

    /// Puts a done or cancelled reminder back. The scheduler re-registers its
    /// notifications once the server has the change.
    func clearReminderResolution(noteId: UUID) {
        let before = findLoadedNote(by: noteId)
        changeStatus(noteId, .unresolved)
        guard let before, let note = findLoadedNote(by: noteId) else { return }
        // Done early and undone: it hasn't happened after all. Cancelled and
        // put back: it counts again if its time has passed.
        if let at = note.occurredAt, at > .now {
            GoalStore.shared.noteRemoved(note)
            ChallengeStore.shared.noteRemoved(note)
        } else if before.cancelledAt != nil {
            GoalStore.shared.noteSaved(note)
            ChallengeStore.shared.noteSaved(note)
        }
    }

    private func changeStatus(_ noteId: UUID, _ status: NoteStatusChange) {
        if var note = findLoadedNote(by: noteId) {
            status.apply(to: &note)
            show(note)
            ProgressStore.shared.noteChanged(on: [note.occurredAt])
        }
        record(noteId) { $0.status.merge(status) }
    }

    // MARK: - Day bookkeeping

    /// The local day a note belongs to, or `nil` for an undated one.
    private func day(of note: MockNote) -> Date? {
        note.occurredAt.map { Calendar.current.startOfDay(for: $0) }
    }

    /// The loaded notes for `day`, or `nil` if that day hasn't been fetched.
    private func loadedNotes(for day: Date) -> [MockNote]? {
        day == selectedDate ? notes : notesByDay[day]
    }

    private func setNotes(_ list: [MockNote], for day: Date) {
        if day == selectedDate, notes != list { notes = list }
        if notesByDay[day] != list { notesByDay[day] = list }
    }

    /// Puts `note` on its day and takes it off any other. A day that hasn't
    /// been loaded is left alone: its fetch will bring the note in.
    private func show(_ note: MockNote) {
        let target = day(of: note) ?? selectedDate
        hide(note.id, except: target)
        if var list = loadedNotes(for: target) {
            if let index = list.firstIndex(where: { $0.id == note.id }) {
                list[index] = note
            } else {
                list.append(note)
            }
            setNotes(Self.sorted(list), for: target)
        }
        WeekStripStore.shared.noteAdded(occurredAt: note.occurredAt)
    }

    /// Takes a note off every loaded day except `keep`, and clears the week
    /// strip's dot for a day that has nothing left.
    private func hide(_ noteId: UUID, except keep: Date? = nil) {
        for day in Set(notesByDay.keys).union([selectedDate]) where day != keep {
            guard var list = loadedNotes(for: day),
                  list.contains(where: { $0.id == noteId }) else { continue }
            list.removeAll { $0.id == noteId }
            setNotes(list, for: day)
            WeekStripStore.shared.noteRemoved(occurredAt: day, remainingForDay: list.count)
        }
    }

    private func announceIfElsewhere(_ note: MockNote) {
        guard let day = day(of: note), day != selectedDate else { return }
        notice = .savedToOtherDay(day)
    }

    /// Oldest first, matching the server's order. Undated notes go last, as
    /// Postgres puts nulls. The sort is stable, so ties keep their order.
    private static func sorted(_ notes: [MockNote]) -> [MockNote] {
        notes.sorted { ($0.occurredAt ?? .distantFuture) < ($1.occurredAt ?? .distantFuture) }
    }

    /// `fetched` as the user should see it: with their unsent changes on top,
    /// and those the server confirmed after the fetch began.
    /// `nil` for `day` means the notes of any day.
    func withLocalChanges(_ fetched: [MockNote], day: Date? = nil, fetchedAt: Date) -> [MockNote] {
        var changes = settled.filter { $0.value.at >= fetchedAt }.mapValues(\.change)
        changes.merge(outbox.changes) { confirmed, unsent in unsent.following(confirmed) }
        // Sent before a type was removed, or read from an older copy.
        let fetched = fetched.map(noteTypes.current)
        guard !changes.isEmpty else { return fetched }

        var result: [MockNote] = fetched.compactMap { note in
            guard let change = changes[note.id] else { return note }
            guard let local = change.applied(to: note), day == nil || self.day(of: local) == day else { return nil }
            return local
        }
        let present = Set(result.map(\.id))
        for (id, change) in changes where !present.contains(id) {
            if let local = change.applied(to: nil), day == nil || self.day(of: local) == day { result.append(local) }
        }
        return Self.sorted(result)
    }

    /// Updates `notes` to match `fetched`, touching only what differs. An
    /// observed array re-renders on every write, even of an equal value, and
    /// for image backgrounds that means a visible flicker.
    private func mergeFetched(_ fetched: [MockNote]) {
        guard notes != fetched else { return }
        notes = fetched
    }

    // MARK: - Sending changes

    /// Stores a change to a note and starts sending it.
    private func record(_ noteId: UUID, _ edit: (inout PendingNoteChange) -> Void) {
        outbox.update(noteId, edit)
        if let change = outbox.changes[noteId] { library.apply(change, to: noteId) }
        Task { await self.sync(noteId) }
    }

    /// Tries again to send everything that's waiting.
    func retryUnsaved() {
        for id in outbox.changes.keys { Task { await self.sync(id) } }
    }

    /// Days with a note that hasn't been sent yet.
    var unsentDays: Set<Date> {
        Set(outbox.changes.values.compactMap { change in
            change.isDeletion ? nil : change.note.flatMap(day(of:))
        })
    }

    /// Reminders among the unsent notes. The scheduler reads reminders from
    /// the server, which doesn't know about these yet.
    var unsentReminders: [ReminderCandidate] {
        outbox.changes.compactMap { id, change in
            guard let note = change.applied(to: findLoadedNote(by: id)),
                  let occurredAt = note.occurredAt, occurredAt > .now,
                  note.completedAt == nil, note.cancelledAt == nil,
                  !note.notificationOffsets.isEmpty
            else { return nil }
            // Not `timelineTitle`: older kinds of note have no text of their own.
            let words = ReminderCandidate.words(title: note.cardTitle, body: note.textBodyBlocks)
            return ReminderCandidate(
                noteId: id,
                title: words.title,
                message: words.message,
                occurredAt: occurredAt,
                notificationOffsets: note.notificationOffsets
            )
        }
    }

    /// Unsent changes that couldn't be stored on this device either.
    var unstoredCount: Int { outbox.unstoredIds.count }

    /// Unsent notes that mustn't fire a reminder from the server's older copy.
    var unsentNoteIds: Set<UUID> { Set(outbox.changes.keys) }

    /// Sends a note's pending change, then whatever was changed meanwhile,
    /// until the server is up to date. On failure the change stays put.
    func sync(_ noteId: UUID) async {
        guard !syncingIds.contains(noteId), let userId = currentUserId() else { return }
        outbox.open(for: userId)
        syncingIds.insert(noteId)
        defer { syncingIds.remove(noteId) }

        // Lets an upload finish if the user leaves the app right after saving.
        let background = UIApplication.shared.beginBackgroundTask(withName: "Save note")
        defer { UIApplication.shared.endBackgroundTask(background) }

        while let change = outbox.changes[noteId] {
            do {
                try await send(change, noteId: noteId, userId: userId)
            } catch {
                // A different user may have signed in while this was waiting.
                guard outbox.userId == userId else { return }
                unsavedNoteIds.insert(noteId)
                lastError = error.localizedDescription
                log.error("Couldn't save note \(noteId), kept for retry: \(error.localizedDescription)")
                LocalReminderScheduler.shared.scheduleDebouncedRefresh()
                return
            }
            guard outbox.userId == userId else { return }
            if change.isDeletion || change.note?.workoutEntries.isEmpty == false {
                ExerciseStore.shared.markStale()
            }
            ProgressStore.shared.markStale()
            settled = settled.filter { $0.value.at > .now - 60 }
            settled[noteId] = (.now, change.following(settled[noteId]?.change))
            if outbox.changes[noteId]?.revision == change.revision {
                outbox.remove(noteId)
            } else {
                outbox.amend(noteId) { $0.needsInsert = false }
            }
        }
        unsavedNoteIds.remove(noteId)
        lastError = nil
        // Finished after the app was left, so the offline copy was written
        // without it.
        if UIApplication.shared.applicationState == .background { library.saveOfflineCopy(userId: userId) }
        LocalReminderScheduler.shared.scheduleDebouncedRefresh()
    }

    private func send(_ change: PendingNoteChange, noteId: UUID, userId: UUID) async throws {
        if let note = change.note, !change.isDeletion {
            var complete = note
            // Library doesn't load background photos, so an occurrence made
            // from there still needs the one its predecessor has.
            if change.needsInsert, note.unreadColumns.contains(.background), let source = note.recurredFromId,
               let predecessor = try await repository.fetchNote(id: source) {
                complete.background = predecessor.background
                complete.unreadColumns = predecessor.unreadColumns
            }
            var uploaded = try await repository.uploadAttachments(of: complete, userId: userId)
            if uploaded != note { adopt(uploaded, replacing: note) }
            try await noteTypes.ensureSent(uploaded.type, userId: userId)
            uploaded.type = noteTypes.current(uploaded.type)
            do {
                try await write(uploaded, change, userId: userId)
            } catch let error as PostgrestError where error.code == PostgrestError.foreignKeyCode {
                // Its type may have been removed on another device.
                let type = await noteTypes.replacement(for: uploaded.type, userId: userId)
                guard type != uploaded.type else { throw error }
                uploaded.type = type
                try await write(uploaded, change, userId: userId)
            }
        }
        try await repository.updateStatus(noteId: noteId, change.status)
    }

    private func write(_ note: MockNote, _ change: PendingNoteChange, userId: UUID) async throws {
        if change.needsInsert {
            outbox.amend(note.id) { $0.insertAttempted = true }
            try await repository.insert(note, userId: userId, onlyIfMissing: change.insertOnlyIfMissing)
        } else if try await !repository.update(note, userId: userId) {
            try await repository.insert(note, userId: userId)
        }
    }

    /// Keeps the references to files that just finished uploading, so a retry
    /// or a later edit doesn't upload them again.
    private func adopt(_ uploaded: MockNote, replacing original: MockNote) {
        if outbox.changes[original.id]?.note == original {
            outbox.amend(original.id) { $0.note = uploaded }
            if let change = outbox.changes[original.id] { library.apply(change, to: original.id) }
        }
        guard var shown = findLoadedNote(by: original.id),
              shown.content == original.content, shown.background == original.background
        else { return }
        shown.content = uploaded.content
        shown.background = uploaded.background
        shown.unreadColumns = uploaded.unreadColumns
        show(shown)
    }

    /// A cancelled request surfaces as either of these, depending on how far
    /// it got.
    private static func isCancellation(_ error: Error) -> Bool {
        error is CancellationError || (error as? URLError)?.code == .cancelled
    }
}
