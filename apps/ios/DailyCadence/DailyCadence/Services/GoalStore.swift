import Foundation
import Observation
import OSLog

/// The user's goals and the days they were done.
///
/// Changes show at once, are written to a file on this iPhone, and are sent
/// from there, so checking something off works without a connection. What
/// hasn't been sent wins over what the server says.
@Observable
final class GoalStore {
    static let shared: GoalStore = {
        let store = GoalStore(root: defaultRoot)
        store.onChange = {
            GoalReminderScheduler.shared.refreshSoon()
            IslandStore.shared.refresh()
        }
        return store
    }()

    /// Every goal that isn't deleted, oldest first.
    private(set) var goals: [Goal] = []
    private(set) var isLoading = false
    /// Fetched since the app opened.
    private(set) var hasLoaded = false
    /// The last fetch failed, so an empty list may not be the whole story.
    private(set) var loadFailed = false
    /// Goes up with every fetch that worked.
    @ObservationIgnored private var loads = 0

    private var completions: [UUID: [CalendarDay: GoalCompletion]] = [:]
    /// Counts for months whose days haven't been fetched.
    private var months: [GoalMonth] = []
    /// Months whose days were all fetched since the app opened, as the first
    /// of the month.
    private var loadedMonths: Set<CalendarDay> = []
    /// The same from before the app was last closed. Those days came back from
    /// the file, but may be out of date.
    private var storedMonths: Set<CalendarDay> = []

    var active: [Goal] { active(on: .today) }
    /// Made ahead of time and still waiting for their first day.
    var upcoming: [Goal] { goals.filter { !$0.isPaused && !$0.hasStarted(by: .today) } }

    /// The goals to do on `day`, leaving out those that begin later.
    func active(on day: CalendarDay) -> [Goal] { goals.filter { !$0.isPaused && $0.hasStarted(by: day) } }
    var paused: [Goal] { goals.filter(\.isPaused) }

    // MARK: Not sent yet

    private struct GoalDay: Hashable, Codable {
        let goalId: UUID
        let day: CalendarDay
    }

    /// The number is new on every change, so finishing a send can tell
    /// whether the same thing changed again meanwhile.
    @ObservationIgnored private var unsentGoals: [UUID: Int] = [:]
    @ObservationIgnored private var unsentDays: [GoalDay: Int] = [:]
    /// Deleted here, still to be deleted on the server.
    @ObservationIgnored private var deleted: [UUID: Goal] = [:]
    /// Unsent days that were done before their month was fetched. The server
    /// may already have them, so they're joined with its copy before sending.
    @ObservationIgnored private var unconfirmed: Set<GoalDay> = []
    /// Notes taken off a day that needs a fetch first: whether they counted
    /// then, or whether another note that day does too, isn't known here.
    private struct Detachment: Codable {
        let noteId: UUID
        let key: GoalDay
        /// The day the note is on now, if it only moved.
        var movedTo: CalendarDay?
    }
    @ObservationIgnored private var detachments: [Detachment] = []
    /// What counting needs to know about a note.
    private struct NoteFacts: Codable {
        let id: UUID
        /// The day it's on.
        let day: CalendarDay?
        /// The day it counts for.
        let happened: CalendarDay?
        let sources: Set<GoalSource>
    }
    /// Notes added, changed or deleted before the goals were fetched. They're
    /// gone through again for goals that weren't here then.
    private struct EarlyNote: Codable {
        let note: NoteFacts
        var previous: NoteFacts?
        var isRemoved = false
        let known: Set<UUID>
        let at: Date
    }
    @ObservationIgnored private var earlyNotes: [EarlyNote] = []
    private struct NoteGoal: Hashable, Codable {
        let noteId: UUID
        let goalId: UUID
    }
    /// Goals the user turned off for a note. It doesn't count for them, even
    /// when the note that did is deleted.
    @ObservationIgnored private var turnedOff: Set<NoteGoal> = []
    @ObservationIgnored private var isSettling = false
    /// Goes up with every change and every confirmed send.
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var isSending = false
    /// Goes up with every sign-out, so work for the last user can't hold up
    /// the next.
    @ObservationIgnored private var session = 0

    var hasUnsent: Bool { !unsentGoals.isEmpty || !unsentDays.isEmpty || !detachments.isEmpty }

    @ObservationIgnored private var userId: UUID?
    private let root: URL?
    private let server: GoalServer
    /// `nil` for a day whose notes haven't been fetched.
    private let notesOn: (Date) -> [MockNote]?
    private let fetchNotesOn: (UUID, Date) async throws -> [MockNote]
    /// Runs after anything that can change when to remind.
    @ObservationIgnored var onChange: () -> Void = {}
    private let queue = DispatchQueue(label: "com.jonsung.DailyCadence.goals", qos: .utility)
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "GoalStore")

    /// `root` `nil` keeps everything in memory.
    init(
        root: URL?, server: GoalServer? = nil,
        notesOn: @escaping (Date) -> [MockNote]? = { TimelineStore.shared.knownNotes(for: $0) },
        fetchNotesOn: ((UUID, Date) async throws -> [MockNote])? = nil
    ) {
        self.root = root
        self.server = server ?? GoalRepository.shared
        self.notesOn = notesOn
        self.fetchNotesOn = fetchNotesOn ?? { try await Self.fetchNotes(userId: $0, on: $1) }
    }

    private static func fetchNotes(userId: UUID, on date: Date) async throws -> [MockNote] {
        let fetchedAt = Date.now, start = Calendar.current.startOfDay(for: date)
        guard let end = Calendar.current.date(byAdding: .day, value: 1, to: start) else { return [] }
        let fetched = try await NotesRepository.shared.fetchNotes(userId: userId, from: start, to: end)
        return TimelineStore.shared.withLocalChanges(fetched, day: start, fetchedAt: fetchedAt)
    }

    private static var defaultRoot: URL? {
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        guard !DevFlags.isUnitTesting, !isPreview else { return nil }
        return URL.applicationSupportDirectory.appending(path: "Goals", directoryHint: .isDirectory)
    }

    // MARK: - Reading

    func goal(_ id: UUID) -> Goal? { goals.first { $0.id == id } }

    func completion(_ goalId: UUID, on day: CalendarDay) -> GoalCompletion? { completions[goalId]?[day] }

    func isDone(_ goalId: UUID, on day: CalendarDay) -> Bool { completion(goalId, on: day) != nil }

    /// Days done in the week `day` is in.
    func doneCount(_ goalId: UUID, inWeekOf day: CalendarDay, calendar: Calendar = .current) -> Int {
        guard let done = completions[goalId] else { return 0 }
        return Goal.week(of: day, calendar: calendar).count { done[$0] != nil }
    }

    /// Goals a note counts toward.
    func goals(countedBy noteId: UUID, on day: CalendarDay) -> [Goal] {
        goals.filter { completion($0.id, on: day)?.noteId == noteId }
    }

    /// Whether a month's own days are here, so they're counted instead of the
    /// server's number for it.
    private func hasDays(of month: CalendarDay) -> Bool { loadedMonths.contains(month) || storedMonths.contains(month) }

    /// Days done since the goal began.
    func total(_ goalId: UUID) -> Int {
        let here = Dictionary(grouping: (completions[goalId] ?? [:]).keys, by: \.monthStart).mapValues(\.count)
        let counted = months.filter { $0.goalId == goalId && !hasDays(of: $0.month) }
        let elsewhere = counted.reduce(0) { $0 + max(0, $1.daysDone - (here[$1.month] ?? 0)) }
        return here.values.reduce(0, +) + elsewhere
    }

    /// Days each goal was done from `start` up to, but not including, `end`,
    /// deleted goals too. Both are the first of a month.
    func counts(from start: CalendarDay, to end: CalendarDay? = nil) -> [UUID: Int] {
        monthly(from: start, to: end).mapValues { $0.values.reduce(0, +) }
    }

    /// The same, by the first day of each month.
    func monthly(from start: CalendarDay, to end: CalendarDay? = nil) -> [UUID: [CalendarDay: Int]] {
        func isIn(_ month: CalendarDay) -> Bool { month >= start && (end.map { month < $0 } ?? true) }
        var result: [UUID: [CalendarDay: Int]] = [:]
        for goalId in Set(completions.keys).union(months.map(\.goalId)) {
            var done = Dictionary(grouping: (completions[goalId] ?? [:]).keys, by: \.monthStart).mapValues(\.count).filter { isIn($0.key) }
            for month in months where month.goalId == goalId && isIn(month.month) && !hasDays(of: month.month) {
                done[month.month] = max(done[month.month] ?? 0, month.daysDone)
            }
            result[goalId] = done
        }
        return result
    }

    /// Every day a goal was done that's on this phone.
    func days(_ goalId: UUID) -> Set<CalendarDay> { Set((completions[goalId] ?? [:]).keys) }

    /// The notes that counted for a goal in a month, newest first.
    func notes(countedBy goalId: UUID, in month: CalendarDay) -> [UUID] {
        (completions[goalId] ?? [:]).values.filter { $0.day.monthStart == month }.sorted { $0.day > $1.day }.compactMap(\.noteId)
    }

    /// The latest days a goal was done, newest first.
    func latest(_ goalId: UUID, limit: Int) -> [GoalCompletion] {
        Array((completions[goalId] ?? [:]).values.sorted { $0.day > $1.day }.prefix(limit))
    }

    /// The weekday it's done on most, 1 = Sunday, when one clearly stands out.
    func favoriteWeekday(_ goalId: UUID, calendar: Calendar = CalendarDay.gregorian) -> Int? {
        let days = (completions[goalId] ?? [:]).keys
        guard days.count >= 8 else { return nil }
        let ranked = Dictionary(grouping: days) { calendar.component(.weekday, from: $0.date()) }.mapValues(\.count).sorted { $0.value > $1.value }
        guard let first = ranked.first, first.value * 10 >= days.count * 3, first.value * 2 >= (ranked.dropFirst().first?.value ?? 0) * 3 else { return nil }
        return first.key
    }

    /// The last day it was done, or the day it began, once that's a while ago.
    func quietSince(_ goal: Goal, today: CalendarDay) -> CalendarDay? {
        guard !goal.isPaused else { return nil }
        let last = (completions[goal.id] ?? [:]).keys.max() ?? goal.firstDay
        return last.adding(10) <= today ? last : nil
    }

    // MARK: - Changing goals

    /// Adds a goal or replaces the one with the same id.
    func save(_ goal: Goal) {
        var goal = goal
        goal.name = String(goal.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Goal.maxNameLength))
        guard !goal.name.isEmpty else { return }
        if let index = goals.firstIndex(where: { $0.id == goal.id }) {
            goals[index] = goal
        } else {
            goals.append(goal)
        }
        record(goal: goal.id)
    }

    func setPaused(_ isPaused: Bool, _ goalId: UUID) {
        guard var goal = goal(goalId) else { return }
        goal.pausedAt = isPaused ? .now : nil
        save(goal)
    }

    /// The days it was done stay on the server: what they earned is kept.
    func delete(_ goalId: UUID) {
        guard var goal = goal(goalId) else { return }
        goal.deletedAt = .now
        deleted[goalId] = goal
        goals.removeAll { $0.id == goalId }
        record(goal: goalId)
    }

    // MARK: - Doing them

    func checkOff(_ goalId: UUID, on day: CalendarDay) {
        guard let goal = goal(goalId), day <= .today, goal.hasStarted(by: day), !isDone(goalId, on: day) else { return }
        set(GoalCompletion(goalId: goalId, day: day, noteId: nil, byHand: true))
    }

    func uncheck(_ goalId: UUID, on day: CalendarDay) {
        guard let completion = completion(goalId, on: day) else { return }
        if let noteId = completion.noteId { turnedOff.insert(NoteGoal(noteId: noteId, goalId: goalId)) }
        completions[goalId]?[day] = nil
        // Asked for by the user, whatever the server has.
        unconfirmed.remove(GoalDay(goalId: goalId, day: day))
        record(goalId, day)
    }

    /// A note was added or changed. `choices` are the goals the user turned
    /// on or off for it; the rest count when the note is of the right kind.
    ///
    /// An edit only counts by itself when it makes the note match for the
    /// first time. Otherwise fixing a typo would bring back a goal the user
    /// had turned off for it.
    func noteSaved(_ note: MockNote, replacing previous: MockNote? = nil, choices: [UUID: Bool] = [:], now: Date = .now) {
        let note = facts(note, now: now), previous = previous.map { facts($0, now: now) }
        remember(EarlyNote(note: note, previous: previous, known: Set(goals.map(\.id)), at: now))
        let day = note.happened
        if previous == nil {
            // Back from Recently Deleted before anyone looked.
            detachments.removeAll { $0.noteId == note.id && $0.key.day == day }
        }

        for (goalId, isOn) in choices {
            let pair = NoteGoal(noteId: note.id, goalId: goalId)
            if isOn { turnedOff.remove(pair) } else { turnedOff.insert(pair) }
        }
        if !choices.isEmpty { store() }

        for goal in goals { count(note, replacing: previous, for: goal, choice: choices[goal.id]) }
    }

    private func count(_ note: NoteFacts, replacing previous: NoteFacts?, for goal: Goal, choice: Bool? = nil) {
        let day = note.happened, oldDay = previous?.day
        let counts = !goal.counts.isDisjoint(with: note.sources)
        let couldCount = previous.map { !goal.counts.isDisjoint(with: $0.sources) } ?? false
        let stillCounts = choice ?? (counts || !couldCount)
        // It moved off a day that's still to be fetched, and changed again.
        if previous != nil {
            let destination = stillCounts ? day : nil
            for index in detachments.indices where detachments[index].noteId == note.id && detachments[index].key.goalId == goal.id
                && detachments[index].movedTo != nil && detachments[index].movedTo != destination {
                detachments[index].movedTo = destination
                store()
            }
        }
        let wasCounted = oldDay.map { completion(goal.id, on: $0)?.noteId == note.id } ?? false
        if let oldDay, wasCounted, oldDay != day {
            detach(note.id, from: goal, on: oldDay)
            if let day { attach(note.id, to: goal, on: day) }
        } else if let oldDay, oldDay != day, mayBeCounted(goal.id, on: oldDay) {
            detachLater(note.id, from: goal, on: oldDay, movedTo: stillCounts ? day : nil)
        }
        switch choice {
        case true?:
            if let day { attach(note.id, to: goal, on: day) }
        case false?:
            if let day { detach(note.id, from: goal, on: day) }
        case nil:
            // Moved off a day another note had already counted for.
            let wasTaken = oldDay.map { old in old != day && completion(goal.id, on: old)?.noteId.map { $0 != note.id } ?? false } ?? false
            let matched = previous?.happened != nil && couldCount
            if counts, !matched || wasTaken {
                guard let day, !goal.isPaused, day >= goal.firstDay else { return }
                let pair = NoteGoal(noteId: note.id, goalId: goal.id)
                // Turned off for it, and it's still the same kind of note.
                guard !turnedOff.contains(pair) || (previous != nil && !couldCount) else { return }
                turnedOff.remove(pair)
                attach(note.id, to: goal, on: day)
            } else if matched, !counts, let day {
                detach(note.id, from: goal, on: day)
            }
        }
    }

    func noteRemoved(_ note: MockNote) {
        remember(EarlyNote(note: facts(note, now: .now), isRemoved: true, known: Set(goals.map(\.id)), at: .now))
        for index in detachments.indices where detachments[index].noteId == note.id { detachments[index].movedTo = nil }
        guard let day = note.occurredAt.map({ CalendarDay($0) }) else { return }
        for goal in goals { detach(note.id, from: goal, on: day) }
    }

    private func facts(_ note: MockNote, now: Date) -> NoteFacts {
        NoteFacts(id: note.id, day: note.occurredAt.map { CalendarDay($0) }, happened: happenedDay(note, now: now),
                  sources: Set(GoalSource.allCases.filter { $0.matches(note) }))
    }

    private func remember(_ note: EarlyNote) {
        guard !hasLoaded, userId != nil else { return }
        earlyNotes.append(note)
        store()
    }

    /// Goes through the notes from before the goals were fetched, for goals
    /// that weren't here yet but already existed.
    private func countEarlyNotes() {
        let notes = earlyNotes
        earlyNotes = []
        for early in notes {
            for goal in goals where !early.known.contains(goal.id) && goal.createdAt <= early.at {
                if !early.isRemoved {
                    count(early.note, replacing: early.previous, for: goal)
                } else if let day = early.note.day {
                    detach(early.note.id, from: goal, on: day)
                }
            }
        }
    }

    /// The day a note counts for. Something planned hasn't happened yet, and
    /// something cancelled didn't.
    private func happenedDay(_ note: MockNote, now: Date) -> CalendarDay? {
        guard let date = note.occurredAt, note.cancelledAt == nil else { return nil }
        let day = CalendarDay(date)
        let hasHappened = date <= now.addingTimeInterval(60) || (note.completedAt != nil && day <= CalendarDay(now))
        return hasHappened ? day : nil
    }

    private func attach(_ noteId: UUID, to goal: Goal, on day: CalendarDay) {
        guard goal.hasStarted(by: day) else { return }
        let key = GoalDay(goalId: goal.id, day: day)
        detachments.removeAll { $0.noteId == noteId && $0.key == key }
        var completion = completion(goal.id, on: day)
            ?? GoalCompletion(goalId: goal.id, day: day, noteId: nil, byHand: false)
        guard completion.noteId == nil else { return }
        completion.noteId = noteId
        set(completion)
    }

    private func detach(_ noteId: UUID, from goal: Goal, on day: CalendarDay, notes: [MockNote]? = nil) {
        if mayBeCounted(goal.id, on: day) { detachLater(noteId, from: goal, on: day) }
        guard var completion = completion(goal.id, on: day), completion.noteId == noteId else { return }
        // Another note that day may count just as well.
        guard let notes = notes ?? notesOn(day.date()) else { return detachLater(noteId, from: goal, on: day) }
        let other = notes.first {
            $0.id != noteId && goal.counts($0) && happenedDay($0, now: .now) == day
                && !turnedOff.contains(NoteGoal(noteId: $0.id, goalId: goal.id))
        }
        completion.noteId = other?.id
        if other != nil || completion.byHand {
            set(completion)
        } else {
            completions[goal.id]?[day] = nil
            record(goal.id, day)
        }
    }

    /// The server may know something about this day that isn't here yet.
    private func mayBeCounted(_ goalId: UUID, on day: CalendarDay) -> Bool {
        if unconfirmed.contains(GoalDay(goalId: goalId, day: day)) { return true }
        guard completion(goalId, on: day) == nil, unsentDays[GoalDay(goalId: goalId, day: day)] == nil,
              !loadedMonths.contains(day.monthStart) else { return false }
        return !hasLoaded || months.contains { $0.goalId == goalId && $0.month == day.monthStart && $0.daysDone > 0 }
    }

    private func detachLater(_ noteId: UUID, from goal: Goal, on day: CalendarDay, movedTo: CalendarDay? = nil) {
        let key = GoalDay(goalId: goal.id, day: day)
        guard !detachments.contains(where: { $0.noteId == noteId && $0.key == key }) else { return }
        detachments.append(Detachment(noteId: noteId, key: key, movedTo: movedTo))
        store()
        Task { await settle() }
    }

    /// Fetches the months `detachments` are about and finishes them. What
    /// can't be fetched stays for the next time.
    private func settle() async {
        guard !isSettling, let userId, !detachments.isEmpty else { return }
        isSettling = true
        let session = session
        defer { if self.session == session { isSettling = false } }
        var failed: Set<GoalDay> = []
        while let next = detachments.first(where: { !failed.contains($0.key) }) {
            let day = next.key.day
            await loadMonth(containing: day.date())
            guard self.session == session else { return }
            guard loadedMonths.contains(day.monthStart) else {
                failed.insert(next.key)
                continue
            }
            var notes: [MockNote] = []
            if completion(next.key.goalId, on: day)?.noteId == next.noteId {
                do {
                    notes = try await fetchNotesOn(userId, day.date())
                } catch {
                    failed.insert(next.key)
                    continue
                }
                guard self.session == session else { return }
            }
            // It may have changed or been called off meanwhile.
            guard let index = detachments.firstIndex(where: { $0.noteId == next.noteId && $0.key == next.key }) else { continue }
            let movedTo = detachments.remove(at: index).movedTo
            if let goal = goal(next.key.goalId), completion(goal.id, on: day)?.noteId == next.noteId, movedTo != day {
                detach(next.noteId, from: goal, on: day, notes: notes)
                if let movedTo { attach(next.noteId, to: goal, on: movedTo) }
            }
            store()
        }
    }

    private func set(_ completion: GoalCompletion) {
        let key = GoalDay(goalId: completion.goalId, day: completion.day)
        if self.completion(key.goalId, on: key.day) == nil, unsentDays[key] == nil, !loadedMonths.contains(key.day.monthStart) {
            unconfirmed.insert(key)
        }
        completions[completion.goalId, default: [:]][completion.day] = completion
        record(completion.goalId, completion.day)
    }

    // MARK: - Sending

    private func record(goal id: UUID) {
        revision += 1
        unsentGoals[id] = revision
        changed()
    }

    private func record(_ goalId: UUID, _ day: CalendarDay) {
        revision += 1
        unsentDays[GoalDay(goalId: goalId, day: day)] = revision
        changed()
    }

    private func changed() {
        store()
        onChange()
        Task {
            await send()
            await settle()
        }
    }

    /// Sends what's waiting. What fails stays for the next time: when the
    /// network is back, when the app opens, or with the next change.
    func send() async {
        guard !isSending, let userId else { return }
        isSending = true
        let session = session
        defer { if self.session == session { isSending = false } }

        var failedGoals: Set<UUID> = []
        var failedDays: Set<GoalDay> = []
        while let (id, sent) = unsentGoals.first(where: { !failedGoals.contains($0.key) }) {
            guard let goal = goal(id) ?? deleted[id] else {
                unsentGoals[id] = nil
                continue
            }
            do {
                try await server.save(goal, userId: userId)
                guard self.userId == userId else { return }
                revision += 1
                if unsentGoals[id] == sent {
                    unsentGoals[id] = nil
                    deleted[id] = nil
                }
                store()
            } catch {
                guard self.userId == userId else { return }
                failedGoals.insert(id)
                log.error("Couldn't send goal \(id): \(error.localizedDescription)")
            }
        }
        // A day can't be stored before its goal. Goals added while this runs
        // wait for the next round.
        while let (key, sent) = unsentDays.first(where: {
            !failedDays.contains($0.key) && unsentGoals[$0.key.goalId] == nil
        }) {
            do {
                if unconfirmed.contains(key) {
                    let month = key.day.monthStart, end = month.adding(32).monthStart
                    let days = try await server.fetchCompletions(userId: userId, from: month, to: end)
                    guard self.session == session else { return }
                    merge(days, from: month, to: end)
                    store()
                    onChange()
                    // It may have changed, or have nothing left to send.
                    guard unsentDays[key] == sent else { continue }
                }
                if let completion = completion(key.goalId, on: key.day) {
                    try await server.save(completion, userId: userId)
                } else {
                    try await server.remove(key.goalId, day: key.day, userId: userId)
                }
                guard self.userId == userId else { return }
                revision += 1
                if unsentDays[key] == sent { unsentDays[key] = nil }
                store()
            } catch {
                guard self.userId == userId else { return }
                failedDays.insert(key)
                log.error("Couldn't send a goal's day: \(error.localizedDescription)")
            }
        }
        // Changed while the days were being sent.
        if unsentGoals.keys.contains(where: { !failedGoals.contains($0) }) { Task { await send() } }
    }

    /// Sends what's waiting, and loads again if that failed before.
    func retry() async {
        guard let userId else { return }
        if loadFailed { return await load(userId: userId) }
        await send()
        await settle()
    }

    // MARK: - Loading

    /// Sends what's waiting, then fetches the goals and their recent days.
    func load(userId: UUID) async {
        open(for: userId)
        guard !isLoading else { return }
        isLoading = true
        let session = session
        defer { if self.session == session { isLoading = false } }
        await send()
        guard self.session == session else { return }

        let start = CalendarDay.today.monthStart.adding(-32).monthStart
        // A change made or sent during the fetch may be missing from the
        // answer. Ask again then.
        for _ in 0..<4 {
            let before = revision
            do {
                async let goalsTask = server.fetchGoals(userId: userId)
                async let daysTask = server.fetchCompletions(userId: userId, from: start, to: nil)
                async let monthsTask = server.fetchMonths(userId: userId)
                let (goals, days, months) = try await (goalsTask, daysTask, monthsTask)
                guard self.userId == userId else { return }
                guard before == revision, !isSending else {
                    await Task.yield()
                    continue
                }
                merge(goals)
                merge(days, from: start, to: nil)
                self.months = months
                // These numbers are newer than the days kept here, apart from
                // what couldn't be sent.
                storedMonths = storedMonths.filter { month in unsentDays.keys.contains { $0.day.monthStart == month } }
                let outdated = dropOutdatedMonths(before: start)
                hasLoaded = true
                loadFailed = false
                loads += 1
                countEarlyNotes()
                store()
                onChange()
                Task {
                    await settle()
                    for month in outdated { await loadMonth(containing: month.date()) }
                }
                return
            } catch {
                guard self.userId == userId, !Task.isCancelled else { return }
                loadFailed = true
                log.error("Couldn't load goals: \(error.localizedDescription)")
                return
            }
        }
        // Too much going on to get a clean answer. `retry` asks again.
        loadFailed = true
    }

    /// Fetches everything again, after a fetch that's already running. False
    /// when the server couldn't be reached.
    func loadLatest() async -> Bool {
        guard let userId else { return false }
        while isLoading {
            guard (try? await Task.sleep(for: .milliseconds(50))) != nil else { return false }
        }
        guard self.userId == userId else { return false }
        let before = loads
        await load(userId: userId)
        return self.userId == userId && loads != before
    }

    /// Lets go of older days kept here that no longer add up to the server's
    /// numbers, because another iPhone changed them. Months with something
    /// unsent stay as they are until it's sent. Returns the months to fetch
    /// again.
    private func dropOutdatedMonths(before start: CalendarDay) -> [CalendarDay] {
        var here = Dictionary(uniqueKeysWithValues: loadedMonths.filter { $0 < start }.map { ($0, [UUID: Int]()) })
        for (goalId, days) in completions {
            for day in days.keys where day < start { here[day.monthStart, default: [:]][goalId, default: 0] += 1 }
        }
        var there: [CalendarDay: [UUID: Int]] = [:]
        for month in months where month.daysDone > 0 { there[month.month, default: [:]][month.goalId] = month.daysDone }
        let unsent = Set(unsentDays.keys.map(\.day.monthStart))
        let outdated = Set(here.keys.filter { !unsent.contains($0) && here[$0] != there[$0] ?? [:] })
        guard !outdated.isEmpty else { return [] }
        completions = completions.mapValues { days in days.filter { !outdated.contains($0.key.monthStart) } }
        loadedMonths.subtract(outdated)
        return outdated.sorted(by: >)
    }

    /// Fetches the days of an older month, for Calendar.
    func loadMonth(containing date: Date) async {
        let month = CalendarDay(date).monthStart
        guard let userId, !goals.isEmpty, !loadedMonths.contains(month), month <= .today else { return }
        let end = month.adding(32).monthStart
        for _ in 0..<4 {
            let before = revision
            guard let days = try? await server.fetchCompletions(userId: userId, from: month, to: end),
                  self.userId == userId else { return }
            guard before == revision, !isSending else { continue }
            merge(days, from: month, to: end)
            store()
            return
        }
    }

    private func merge(_ fetched: [Goal]) {
        var result = fetched.filter { unsentGoals[$0.id] == nil }
        result += goals.filter { unsentGoals[$0.id] != nil }
        result.sort { $0.createdAt < $1.createdAt }
        if goals != result { goals = result }
    }

    private func merge(_ fetched: [GoalCompletion], from start: CalendarDay, to end: CalendarDay?) {
        var result = completions
        let confirmed = unconfirmed.filter { $0.day >= start && (end == nil || $0.day < end!) }
        // Done and taken back before anyone looked: the server's copy stands.
        for key in confirmed where completion(key.goalId, on: key.day) == nil { unsentDays[key] = nil }
        for goalId in result.keys {
            result[goalId] = result[goalId]?.filter { day, _ in
                day < start || (end.map { day >= $0 } ?? false)
                    || unsentDays[GoalDay(goalId: goalId, day: day)] != nil
            }
        }
        for item in fetched {
            let key = GoalDay(goalId: item.goalId, day: item.day)
            if unsentDays[key] == nil {
                result[item.goalId, default: [:]][item.day] = item
            } else if confirmed.contains(key), var joined = completion(item.goalId, on: item.day) {
                joined.noteId = item.noteId ?? joined.noteId
                joined.byHand = joined.byHand || item.byHand
                result[item.goalId, default: [:]][item.day] = joined
            }
        }
        unconfirmed.subtract(confirmed)
        if completions != result { completions = result }

        var month = start
        let last = end ?? CalendarDay.today.monthStart.adding(32).monthStart
        while month < last {
            loadedMonths.insert(month)
            month = month.adding(32).monthStart
        }
    }

    // MARK: - On this iPhone

    private struct Saved: Codable {
        var goals: [Goal]
        var deleted: [Goal]
        var completions: [GoalCompletion]
        var months: [GoalMonth]
        var unsentGoals: Set<UUID>
        var unsentDays: Set<GoalDay>
        var detachments: [Detachment]?
        var unconfirmed: Set<GoalDay>?
        var earlyNotes: [EarlyNote]?
        var loadedMonths: Set<CalendarDay>?
        var turnedOff: Set<NoteGoal>?
    }

    /// Switches to `userId` and reads back their goals from this iPhone.
    func open(for userId: UUID) {
        guard self.userId != userId else { return }
        if self.userId != nil { close() }
        self.userId = userId
        queue.sync {}
        guard let file = file(for: userId), let data = try? Data(contentsOf: file) else { return }
        do {
            let saved = try PropertyListDecoder().decode(Saved.self, from: data)
            goals = saved.goals
            deleted = Dictionary(saved.deleted.map { ($0.id, $0) }) { $1 }
            for item in saved.completions { completions[item.goalId, default: [:]][item.day] = item }
            months = saved.months
            for id in saved.unsentGoals { revision += 1; unsentGoals[id] = revision }
            for key in saved.unsentDays { revision += 1; unsentDays[key] = revision }
            detachments = saved.detachments ?? []
            unconfirmed = saved.unconfirmed ?? []
            earlyNotes = saved.earlyNotes ?? []
            storedMonths = saved.loadedMonths ?? []
            turnedOff = saved.turnedOff ?? []
        } catch {
            log.error("Unreadable goals file: \(error.localizedDescription)")
        }
    }

    /// Forgets the user's goals on sign-out. Their file only stays while it
    /// holds something the server doesn't have.
    func resetForUserChange() {
        if let userId, !hasUnsent, earlyNotes.isEmpty { removeFile(of: userId) }
        close()
        onChange()
    }

    /// For account deletion.
    func erase(userId: UUID) {
        if self.userId == userId { close() }
        removeFile(of: userId)
    }

    private func close() {
        session += 1
        (isLoading, isSending, isSettling) = (false, false, false)
        userId = nil
        goals = []
        completions = [:]
        months = []
        loadedMonths = []
        storedMonths = []
        unsentGoals = [:]
        unsentDays = [:]
        detachments = []
        unconfirmed = []
        earlyNotes = []
        turnedOff = []
        deleted = [:]
        hasLoaded = false
        loadFailed = false
    }

    /// Blocks until queued file work is done. For tests.
    func flush() { queue.sync {} }

    private func file(for userId: UUID) -> URL? {
        root?.appending(path: "\(userId.uuidString.lowercased()).plist")
    }

    private func removeFile(of userId: UUID) {
        guard let file = file(for: userId) else { return }
        queue.async { try? FileManager.default.removeItem(at: file) }
    }

    private func store() {
        guard let userId, let root, let file = file(for: userId) else { return }
        let saved = Saved(
            goals: goals, deleted: Array(deleted.values), completions: completions.values.flatMap(\.values),
            months: months, unsentGoals: Set(unsentGoals.keys), unsentDays: Set(unsentDays.keys),
            detachments: detachments, unconfirmed: unconfirmed, earlyNotes: earlyNotes,
            loadedMonths: loadedMonths.union(storedMonths), turnedOff: turnedOff
        )
        do {
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(saved)
            queue.async { [log] in
                do {
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                    try data.write(to: file, options: .atomic)
                } catch {
                    log.error("Couldn't store goals: \(error.localizedDescription)")
                }
            }
        } catch {
            log.error("Couldn't encode goals: \(error.localizedDescription)")
        }
    }
}
