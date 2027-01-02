import AVFoundation
import Foundation
import Observation
import OSLog
import Supabase
import UIKit

/// The user's challenges and what was done on each day of them.
/// Each change is kept here until the server has it too.
@Observable
final class ChallengeStore {
    static let shared: ChallengeStore = {
        let preview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        guard !DevFlags.isUnitTesting, !preview else { return ChallengeStore() }
        #if DEBUG
        if ChallengeExample.page != nil { return ChallengeStore() }
        #endif
        let root = URL.applicationSupportDirectory.appending(path: "Challenges", directoryHint: .isDirectory)
        let store = ChallengeStore(root: root, server: ChallengeRepository.shared, media: MediaStorageProvider.current,
                                   bookHistory: { ProgressStore.shared.notes.filter { $0.type == .book } }) {
            DevFlags.today?.addingTimeInterval(12 * 3600) ?? .now
        }
        store.onChange = {
            ChallengeReminderScheduler.shared.refreshSoon()
            IslandStore.shared.refresh()
        }
        return store
    }()

    /// Every challenge that isn't deleted, oldest first.
    private(set) var challenges: [Challenge] = []
    /// Every challenge and every day of them is here, not just some pages.
    private(set) var hasLoaded = false
    /// The last fetch failed. What was on this iPhone is still here.
    private(set) var loadFailed = false
    /// A reminder opened this challenge. The Goals tab clears it after navigating.
    var opened: UUID?

    private struct Key: Codable, Hashable {
        let id: UUID
        let day: CalendarDay
    }

    /// A note can be saved before we know which challenges are on another phone.
    private struct EarlyNote: Codable {
        var note: ChallengeMatcher.Note
        var known: Set<UUID>
    }

    private struct Stored<Value: Decodable>: Decodable {
        let value: Value?
        init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
    }

    private struct Saved: Codable {
        var all: [UUID: Challenge] = [:]
        var days: [UUID: [CalendarDay: ChallengeDay]] = [:]
        var unsent: Set<UUID> = []
        var unsentDays: Set<Key> = []
        var early: [UUID: EarlyNote] = [:]
        var removing: [MediaRef: Key] = [:]
        var incomplete: Set<UUID> = []
        var needsBackup = false

        private enum CodingKeys: CodingKey { case all, days, unsent, unsentDays, early, removing, incomplete }

        init() {}

        init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            incomplete = try box.decodeIfPresent(Set<UUID>.self, forKey: .incomplete) ?? []
            let list = try box.decode([UUID: Stored<Challenge>].self, forKey: .all)
            for (id, row) in list {
                if let item = row.value, item.id == id { all[id] = item }
                else { incomplete.insert(id); needsBackup = true }
            }
            let records = try box.decode([UUID: [CalendarDay: Stored<ChallengeDay>]].self, forKey: .days)
            for (id, rows) in records {
                for (date, row) in rows {
                    if let item = row.value, item.challengeId == id, item.day == date {
                        days[id, default: [:]][date] = item
                    } else {
                        incomplete.insert(id)
                        needsBackup = true
                    }
                }
            }
            unsent = try box.decodeIfPresent(Set<UUID>.self, forKey: .unsent) ?? []
            unsentDays = try box.decodeIfPresent(Set<Key>.self, forKey: .unsentDays) ?? []
            let waiting = try box.decodeIfPresent([UUID: Stored<EarlyNote>].self, forKey: .early) ?? [:]
            early = waiting.compactMapValues(\.value)
            if early.count != waiting.count { needsBackup = true }
            removing = try box.decodeIfPresent([MediaRef: Key].self, forKey: .removing) ?? [:]
        }
    }

    private var saved = Saved()
    var hasUnsent: Bool {
        !saved.unsent.isEmpty || !saved.unsentDays.isEmpty || !saved.removing.isEmpty || !saved.early.isEmpty
    }

    private let files: ChallengeFiles
    private let server: ChallengeServer?
    private let media: (any MediaStorage)?
    private let bookHistory: () -> [LookBackNote]
    private let now: () -> Date
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "ChallengeStore")
    @ObservationIgnored private var onChange: () -> Void = {}
    @ObservationIgnored private var userId: UUID?
    @ObservationIgnored private var session = 0
    @ObservationIgnored private var fetching: Task<Bool, Never>?
    @ObservationIgnored private var fetchedAt: Date?
    @ObservationIgnored private var sending: Task<Void, Never>?
    @ObservationIgnored private var uploading: (key: Key, ref: MediaRef)?
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var rollover: Task<Void, Never>?
    private var clockChange = 0

    /// Without a root or a server, everything stays in memory.
    init(root: URL? = nil, server: ChallengeServer? = nil, media: (any MediaStorage)? = nil,
         files: ChallengeFiles? = nil, bookHistory: @escaping () -> [LookBackNote] = { [] },
         now: @escaping () -> Date = { .now }) {
        self.files = files ?? ChallengeFiles(root: root)
        self.server = server
        self.media = media
        self.bookHistory = bookHistory
        self.now = now
    }

    // MARK: - Reading

    func challenge(_ id: UUID) -> Challenge? {
        guard let challenge = saved.all[id], challenge.deletedAt == nil else { return nil }
        return challenge
    }

    /// Today, by when the challenge's day ends.
    func today(for challenge: Challenge) -> CalendarDay {
        _ = clockChange
        return challenge.day(at: now())
    }

    /// A page can still be open at 2 AM. Wake it at the next day boundary.
    func refreshClock() {
        clockChange += 1
        onChange()
        rollover?.cancel()
        guard files.root != nil, userId != nil else { return }
        let calendar = CalendarDay.gregorian, date = Date.now
        let times = Set(challenges.filter { $0.leftAt == nil && $0.endsOn >= $0.day(at: date) }.map(\.dayEndsAt))
        let next = times.compactMap { minutes in
            calendar.nextDate(after: date, matching: DateComponents(hour: minutes / 60, minute: minutes % 60), matchingPolicy: .nextTime)
        }.min()
        guard let next else { return }
        rollover = Task { [weak self] in
            try? await Task.sleep(for: .seconds(next.timeIntervalSince(date) + 0.1))
            if !Task.isCancelled { self?.refreshClock() }
        }
    }

    var current: [Challenge] {
        challenges.filter { challenge in
            switch challenge.status(today: today(for: challenge)) {
            case .active, .upcoming: true
            case .finished: !challenge.hasSeenEnd
            case .left: false
            }
        }
    }

    var past: [Challenge] {
        challenges.filter { [.finished, .left].contains($0.status(today: today(for: $0))) }.sorted { $0.startsOn > $1.startsOn }
    }

    func day(_ challengeId: UUID, on day: CalendarDay) -> ChallengeDay {
        saved.days[challengeId]?[day] ?? ChallengeDay(challengeId: challengeId, day: day)
    }

    /// Every day something is saved for, oldest first, earlier tries too.
    func allDays(_ challengeId: UUID) -> [ChallengeDay] {
        (saved.days[challengeId] ?? [:]).values.sorted { $0.day < $1.day }
    }

    func progress(_ challenge: Challenge) -> ChallengeProgress {
        let challenge = self.challenge(challenge.id) ?? challenge
        return ChallengeProgress(challenge, today: today(for: challenge)) { self.day(challenge.id, on: $0).isComplete(for: challenge) }
    }

    /// Whether the other phones' checks are in, so a day without one was really missed.
    var knowsMissedDays: Bool { server == nil || (fetchedAt != nil && fetching == nil) }

    /// The latest day that's over, wasn't finished, and hasn't been answered yet.
    /// A question that's already open uses `evenIfUpdating`, so a fetch can't answer it.
    func missedDay(_ challenge: Challenge, evenIfUpdating: Bool = false) -> CalendarDay? {
        guard let challenge = self.challenge(challenge.id), !saved.incomplete.contains(challenge.id),
              evenIfUpdating || knowsMissedDays else { return nil }
        let today = today(for: challenge)
        guard challenge.status(today: today) == .active else { return nil }
        for number in (1..<challenge.number(of: today)).reversed() {
            let day = challenge.day(numbered: number)
            if !challenge.keptGoing.contains(day), !self.day(challenge.id, on: day).isComplete(for: challenge) { return day }
        }
        return nil
    }

    // MARK: - Changing

    /// Two quick taps must still have an order after the server rounds to milliseconds.
    private func timestamp(after last: Date?) -> Date {
        max(now(), (last ?? .distantPast).addingTimeInterval(0.002))
    }

    func save(_ challenge: Challenge) {
        var challenge = challenge
        let previous = saved.all[challenge.id]
        if let previous {
            guard previous.deletedAt == nil else { return }
            if challenge.earlierTries.count < previous.earlierTries.count {
                challenge.startsOn = previous.startsOn
                challenge.keptGoing = previous.keptGoing
                challenge.leftAt = previous.leftAt
                challenge.hasSeenEnd = previous.hasSeenEnd
            } else {
                challenge.keptGoing.formUnion(previous.keptGoing)
                challenge.leftAt = previous.leftAt ?? challenge.leftAt
                challenge.hasSeenEnd = previous.hasSeenEnd || challenge.hasSeenEnd
            }
            challenge.startingPages = previous.startingPages
            challenge.earlierTries = previous.earlierTries
            challenge.changedAt = previous.changedAt
            var decisions = previous
            decisions.hasSeenEnd = challenge.hasSeenEnd
            decisions.keptGoing = challenge.keptGoing
            decisions.leftAt = challenge.leftAt
            if challenge != decisions { challenge.changedAt = timestamp(after: previous.changedAt) }
            challenge.dateTasks(from: previous, on: today(for: previous))
        } else {
            challenge.changedAt = timestamp(after: nil)
        }
        commit(challenge)
    }

    private func commit(_ challenge: Challenge) {
        saved.all[challenge.id] = challenge
        saved.unsent.insert(challenge.id)
        if challenge.deletedAt != nil { discardDays(challenge.id) }
        updateList()
        changed()
    }

    private func updateList() {
        let list = saved.all.values.filter { $0.deletedAt == nil }.sorted { $0.createdAt < $1.createdAt }
        if challenges != list {
            challenges = list
            refreshClock()
        }
    }

    func leave(_ id: UUID) {
        guard var challenge = challenge(id) else { return }
        challenge.leftAt = now()
        save(challenge)
    }

    func delete(_ id: UUID) {
        guard var challenge = challenge(id) else { return }
        VisionBoardStore.shared.deleteBoard(for: id)
        challenge.deletedAt = now()
        save(challenge)
    }

    /// Keep the marker pending until the server's days are gone too.
    private func discardDays(_ id: UUID) {
        if opened == id { opened = nil }
        saved.unsent.insert(id)
        saved.unsentDays = saved.unsentDays.filter { $0.id != id }
        if let uploading, uploading.key.id == id { saved.removing[uploading.ref] = uploading.key }
        // Early notes can still count for other challenges. Only live ones replay them.
        for day in (saved.days.removeValue(forKey: id) ?? [:]).values {
            queuePhotos(in: day)
            if let userId {
                for photo in day.photos { files.remove(photo, userId: userId) }
            }
        }
    }

    private func queuePhotos(in day: ChallengeDay) {
        let key = Key(id: day.challengeId, day: day.day)
        for photo in day.photos { queueRemoval(photo, key: key) }
    }

    private func queueRemoval(_ photo: ChallengeDay.Photo, key: Key) {
        // An upload can arrive without its answer reaching the phone. The names
        // are known, and deleting a file that isn't there does nothing.
        func expected(_ small: Bool) -> MediaRef? {
            guard let media, let userId else { return nil }
            return MediaRef(provider: media.providerId, path: userId.uuidString.lowercased() + "/" + photo.filename(small))
        }
        for ref in [photo.full ?? expected(false), photo.thumbnail ?? expected(true)].compactMap({ $0 }) {
            // A bad reference in a day must never delete a note's file.
            if let media, ref.provider != media.providerId { continue }
            if ref.provider == SupabaseStorageImpl.id {
                guard let userId else { continue }
                let folder = userId.uuidString.lowercased() + "/"
                guard ref.path == folder + photo.filename(false) || ref.path == folder + photo.filename(true) else { continue }
            }
            saved.removing[ref] = key
        }
    }

    func setDone(_ isDone: Bool, task: UUID, challenge: UUID, on day: CalendarDay) {
        change(challenge, day) { item, tasks in
            guard let target = tasks.first(where: { $0.id == task }) else { return }
            let old = item.entries[task]
            let time = timestamp(after: old?.changedAt)
            if isDone, var entry = old, entry.isDone {
                entry.byHand = true
                entry.changedAt = time
                item.entries[task] = entry
            } else {
                if !isDone {
                    // A spare match mustn't put the check back on the next merge.
                    let used = Set(tasks.compactMap { item.entries[$0.id]?.noteId })
                    var ignored = item.ignoredNotes ?? []
                    if let note = old?.noteId { ignored.insert(note) }
                    for note in (item.notes ?? [:]).values where note.matches(target) && !used.contains(note.id) {
                        ignored.insert(note.id)
                    }
                    item.ignoredNotes = ignored
                }
                item.entries[task] = .init(isDone: isDone, byHand: isDone, target: isDone ? target.amount : nil, changedAt: time)
            }
        }
    }

    func setMark(_ mark: ChallengeDay.Mark, challenge: UUID, on day: CalendarDay) {
        change(challenge, day) { item, _ in
            item.mark = mark
            item.markChangedAt = timestamp(after: item.markChangedAt)
        }
    }

    func markAllDone(challenge id: UUID, on day: CalendarDay) {
        change(id, day) { item, tasks in
            for task in tasks where !item.isDone(task.id) {
                item.entries[task.id] = .init(isDone: true, byHand: true, target: task.amount,
                                              changedAt: timestamp(after: item.entries[task.id]?.changedAt))
            }
        }
    }

    /// Catch up in one save. A day may have been answered elsewhere since the sheet opened.
    func markAllDone(challenge id: UUID, on days: [CalendarDay]) {
        guard let challenge = challenge(id) else { return }
        let today = today(for: challenge)
        guard challenge.status(today: today) == .active else { return }
        var didChange = false
        for date in days where date < today && challenge.contains(date) && !challenge.keptGoing.contains(date) {
            var item = day(id, on: date)
            let missing = challenge.tasks(on: date).filter { !item.isDone($0.id) }
            guard !missing.isEmpty else { continue }
            for task in missing {
                item.entries[task.id] = .init(isDone: true, byHand: true, target: task.amount,
                                              changedAt: timestamp(after: item.entries[task.id]?.changedAt))
            }
            record(item)
            didChange = true
        }
        if didChange { changed() }
    }

    func keepGoing(_ id: UUID) {
        guard !saved.incomplete.contains(id), var challenge = challenge(id) else { return }
        let today = today(for: challenge)
        guard challenge.status(today: today) == .active else { return }
        for number in 1..<challenge.number(of: today) {
            let date = challenge.day(numbered: number)
            if !day(id, on: date).isComplete(for: challenge) { challenge.keptGoing.insert(date) }
        }
        commit(challenge)
    }

    /// Today becomes day 1. Everything from before is kept.
    func startOver(_ id: UUID) {
        guard !saved.incomplete.contains(id), var challenge = challenge(id) else { return }
        let today = today(for: challenge)
        guard today > challenge.startsOn else { return }
        challenge.earlierTries.append(.init(start: challenge.startsOn, end: min(challenge.endsOn, today.adding(-1)),
                                           tasks: challenge.tasks + challenge.removedTasks))
        for index in challenge.tasks.indices { challenge.tasks[index].addedOn = nil }
        challenge.removedTasks = []
        challenge.startingPages = [:]
        challenge.changedAt = timestamp(after: challenge.changedAt)
        challenge.tasksChangedAt = challenge.changedAt
        (challenge.startsOn, challenge.keptGoing) = (today, [])
        (challenge.leftAt, challenge.hasSeenEnd) = (nil, false)
        commit(challenge)
    }

    private func canEdit(_ date: CalendarDay, in challenge: Challenge) -> Bool {
        date <= today(for: challenge) && (challenge.contains(date) ||
            challenge.earlierTries.contains { date >= $0.start && date <= $0.end })
    }

    private func change(_ id: UUID, _ date: CalendarDay, _ edit: (inout ChallengeDay, [ChallengeTask]) -> Void) {
        guard let challenge = challenge(id), canEdit(date, in: challenge) else { return }
        var item = day(id, on: date)
        edit(&item, challenge.tasks(on: date))
        guard item != day(id, on: date) else { return }
        record(item)
        changed()
    }

    private func record(_ item: ChallengeDay) {
        var item = item
        if item.markChangedAt == .distantPast, let challenge = challenge(item.challengeId), item.isComplete(for: challenge),
           let last = saved.days.values.joined().map(\.value).max(by: { $0.markChangedAt < $1.markChangedAt }),
           last.markChangedAt > .distantPast {
            // A finished day starts with the last mark picked. Keeping that
            // mark's date lets one picked on another phone win.
            (item.mark, item.markChangedAt) = (last.mark, last.markChangedAt)
        }
        saved.days[item.challengeId, default: [:]][item.day] = item
        saved.unsentDays.insert(Key(id: item.challengeId, day: item.day))
    }

    private func changed() {
        revision += 1
        store()
        onChange()
        startSending()
    }

    // MARK: - Counting notes

    func noteSaved(_ note: MockNote, replacing previous: MockNote? = nil) {
        guard !note.isChallengeCard, previous != nil || note.occurredAt != nil else { return }
        apply(ChallengeMatcher.facts(note, now: now()))
    }

    func noteRemoved(_ note: MockNote) {
        guard !note.isChallengeCard else { return }
        apply(.init(id: note.id, at: note.occurredAt, changedAt: now()))
    }

    private func apply(_ note: ChallengeMatcher.Note) {
        guard userId != nil || !challenges.isEmpty else { return }
        var didChange = false
        var counted = Set<UUID>()
        for challenge in challenges where !saved.incomplete.contains(challenge.id) && count(note, for: challenge) {
            counted.insert(challenge.id)
            updatePages(challenge)
            didChange = true
        }
        // The next fetch may bring a challenge or a matching day we haven't seen.
        if server != nil {
            saved.early[note.id] = EarlyNote(note: note, known: counted)
            didChange = true
        }
        if didChange { changed() }
    }

    /// Find the old match by id. The note can have moved, or the day end
    /// can have changed since the note was saved.
    private func count(_ note: ChallengeMatcher.Note, for challenge: Challenge) -> Bool {
        let today = today(for: challenge)
        guard [.active, .finished].contains(challenge.status(today: today)) else { return false }
        let id = challenge.id
        let date = note.at.map { challenge.day(at: $0) }
        var ignored = false, changed = false
        for var item in (saved.days[id] ?? [:]).values where challenge.contains(item.day) {
            if item.ignoredNotes?.contains(note.id) == true { ignored = true }
            guard let old = item.notes?[note.id], !old.kinds.isEmpty,
                  item.day != date || note.kinds.isEmpty || !item.matchingTasks(for: challenge).contains(where: note.matches)
            else { continue }
            let time = timestamp(after: old.changedAt)
            item.notes?[note.id] = old.removed(at: time)
            ChallengeMatcher.count(in: &item, for: challenge, at: time)
            record(item)
            changed = true
        }
        guard let date, challenge.contains(date), date <= today else { return changed }
        var item = day(id, on: date)
        guard item.matchingTasks(for: challenge).contains(where: note.matches) else { return changed }
        var facts = note
        let old = item.notes?[note.id]
        facts.changedAt = timestamp(after: old?.changedAt)
        if let book = old?.book, book.title != note.book?.title || book.details?.pagesRead != note.book?.details?.pagesRead {
            // Only an edit to the reading itself can invalidate a saved page count.
            for (task, entry) in item.entries where entry.noteId == note.id && entry.amount != nil {
                item.entries[task]?.amount = nil
                item.entries[task]?.changedAt = timestamp(after: entry.changedAt)
            }
        }
        if item.notes == nil { item.notes = [:] }
        item.notes?[note.id] = facts
        if ignored { item.ignoredNotes = (item.ignoredNotes ?? []).union([note.id]) }
        ChallengeMatcher.count(in: &item, for: challenge, at: facts.changedAt)
        record(item)
        return true
    }

    // MARK: - Reading and totals

    struct Book: Hashable {
        var title: String
        var cover: BookCover?
        var page: Int
        var pageCount: Int?
        /// At the pace of the last week. Nil when it can't be told.
        var daysLeft: Int?
    }

    private func thisTry(_ challenge: Challenge) -> [ChallengeDay] {
        let last = min(today(for: challenge), challenge.leftAt.map { challenge.day(at: $0) } ?? challenge.endsOn)
        return allDays(challenge.id).filter { challenge.contains($0.day) && $0.day <= last }
    }

    /// Progress can finish loading after the challenge days arrive.
    func bookHistoryLoaded() {
        var updated = false
        for challenge in challenges where !saved.incomplete.contains(challenge.id) {
            if updatePages(challenge) { updated = true }
        }
        if updated { changed() }
    }

    /// Page 96 after page 84 adds 12 pages. An edit to an earlier note can
    /// change the amount on the next day too.
    @discardableResult
    private func updatePages(_ challenge: Challenge) -> Bool {
        guard (challenge.tasks + challenge.removedTasks).contains(where: { $0.kind == .read }) else { return false }
        var previous = challenge.startingPages.filter { $0.value > 0 }
        var updated = false
        lazy var history = bookHistory()
        for var day in thisTry(challenge) {
            let tasks = challenge.tasks(on: day.day)
            let readings = day.entries.filter { task, entry in
                entry.isDone && entry.book != nil && tasks.contains { $0.id == task && $0.kind == .read }
            }
            for (task, entry) in readings.sorted(by: { left, right in
                let a = left.value.noteId.flatMap { day.notes?[$0]?.at }
                let b = right.value.noteId.flatMap { day.notes?[$0]?.at }
                return (a ?? .distantPast) < (b ?? .distantPast)
            }) {
                guard let id = entry.noteId, let book = day.notes?[id]?.book,
                      let page = book.details?.pagesRead, page > 0 else { continue }
                let title = book.title.lowercased()
                if previous[title] == nil, !title.isEmpty {
                    // Joining halfway through a book doesn't count the earlier pages.
                    let prior = history.filter {
                        $0.title.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() == title &&
                        ($0.details?.pagesRead ?? 0) > 0 && challenge.day(at: $0.occurredAt) < challenge.startsOn
                    }.max { $0.occurredAt < $1.occurredAt }
                    if let start = prior?.details?.pagesRead {
                        previous[title] = start
                        saved.all[challenge.id]?.startingPages[title] = start
                        saved.unsent.insert(challenge.id)
                    }
                }
                let amount = previous[title].map { Double(max(0, page - $0)) }
                if !title.isEmpty { previous[title] = page }
                if let amount, entry.amount != amount {
                    updated = true
                    day.entries[task]?.amount = amount
                    record(day)
                }
            }
        }
        if saved.all[challenge.id]?.startingPages != challenge.startingPages {
            updateList()
            updated = true
        }
        return updated
    }

    func book(_ challenge: Challenge) -> Book? {
        let records = thisTry(challenge).flatMap { ($0.notes ?? [:]).values }
        let known = Set(records.compactMap(\.at))
        let end = min(now(), challenge.leftAt ?? .distantFuture)
        // Progress can already have Book notes from earlier in this try.
        // A local edit or deletion takes precedence over its cached copy.
        let earlier = bookHistory().filter {
            $0.occurredAt <= end && challenge.contains(challenge.day(at: $0.occurredAt)) && !known.contains($0.occurredAt)
        }
        let notes = (records.compactMap(\.book) + earlier).filter { !$0.title.isEmpty }
            .sorted { $0.occurredAt > $1.occurredAt }
        guard let latest = notes.first(where: { ($0.details?.pagesRead ?? 0) > 0 }),
              let page = latest.details?.pagesRead else { return nil }
        let same = notes.filter { $0.title.lowercased() == latest.title.lowercased() }
        let count = same.lazy.compactMap { $0.details?.pageCount }.first
        let cover = same.lazy.compactMap { $0.details?.cover }.first
        var result = Book(title: latest.title, cover: cover, page: page, pageCount: count)
        let today = today(for: challenge)
        guard let count, count > page, same.first?.details?.bookStatus != .finished,
              let first = same.last(where: { note in
                  note.details?.pagesRead != nil && challenge.day(at: note.occurredAt) >= today.adding(-7)
              }), let start = first.details?.pagesRead, page > start else { return result }
        let elapsed = challenge.number(of: today) - challenge.number(of: challenge.day(at: first.occurredAt))
        guard elapsed > 0, challenge.day(at: latest.occurredAt) > challenge.day(at: first.occurredAt) else { return result }
        let estimate = (Double(count - page) * Double(elapsed) / Double(page - start)).rounded(.up)
        result.daysLeft = Int(exactly: estimate)
        return result
    }

    func totals(_ challenge: Challenge) -> ChallengeTotals {
        let challenge = self.challenge(challenge.id) ?? challenge
        var workouts = 0, photos = 0, done = 0
        var meters = 0.0, pages = 0.0, water = 0.0
        var waterUnit: ChallengeTask.Unit?
        var books = Set<String>()
        for day in thisTry(challenge) {
            if day.isComplete(for: challenge) { done += 1 }
            photos += day.photos.count
            for task in challenge.tasks(on: day.day) {
                guard let entry = day.entries[task.id], entry.isDone else { continue }
                let amount = entry.amount ?? entry.target ?? task.amount ?? 0
                switch task.kind {
                case .walk:
                    meters += entry.meters ?? 0
                case .workout, .outdoorWorkout:
                    workouts += 1
                    let outdoor = entry.noteId.flatMap { day.notes?[$0] }?.kinds.contains(.outdoorWorkout)
                    if outdoor ?? (task.kind != .workout) { meters += entry.meters ?? 0 }
                case .water:
                    guard let unit = task.unit, let liters = Self.liters[unit] else { continue }
                    waterUnit = unit
                    water += amount * liters
                case .read:
                    if let title = entry.book?.lowercased(), !title.isEmpty { books.insert(title) }
                    if task.unit == .pages || entry.amount != nil { pages += amount }
                case .photo:
                    if day.photos.isEmpty { photos += 1 }
                default: break
                }
            }
        }
        var lines: [ChallengeTotals.Line] = []
        func add(_ amount: Double, _ one: String, _ many: String) {
            let format = FloatingPointFormatStyle<Double>.number.precision(.fractionLength(0...1))
            let value = amount.formatted(format)
            guard amount > 0, value != 0.0.formatted(format) else { return }
            lines.append(.init(value: value, label: amount == 1 ? one : many))
        }
        add(Double(workouts), "workout", "workouts")
        if Locale.current.measurementSystem == .us { add(meters / 1609.344, "mile outside", "miles outside") }
        else { add(meters / 1000, "kilometer outside", "kilometers outside") }
        if let unit = waterUnit, let size = Self.liters[unit] {
            add(water / size, "\(unit.rawValue.dropLast()) of water", "\(unit.rawValue) of water")
        }
        add(pages, "page", "pages")
        add(Double(books.count), "book", "books")
        add(Double(photos), "photo", "photos")
        if challenge.tasks(on: today(for: challenge)).count == 1, done > 0 {
            lines.append(.init(value: "\(done)", label: "of \(challenge.length) \(challenge.length == 1 ? "day" : "days")"))
        }
        return ChallengeTotals(lines: Array(lines.prefix(6)))
    }

    private static let liters: [ChallengeTask.Unit: Double] = [.liters: 1, .gallons: 3.785411784, .ounces: 3.785411784 / 128]

    // MARK: - Photos

    enum PhotoSource {
        case image(Data)
        case video(URL)
    }

    private enum PhotoError: LocalizedError {
        case tooLong, unreadable, notSaved
        var errorDescription: String? {
            switch self {
            case .tooLong: "This video is longer than 10 seconds. Trim it and try again."
            case .unreadable: "Couldn’t open this photo or video. Try another one."
            case .notSaved: "Couldn’t save this on your iPhone. Check your free space and try again."
            }
        }
    }

    private nonisolated struct Picture: Sendable {
        let full: Data
        let thumbnail: Data
        let aspect: Double
        var seconds: Double?
    }

    private static func picture(_ source: PhotoSource) async throws -> Picture {
        switch source {
        case .image(let data):
            return try await Task.detached(priority: .userInitiated) {
                guard let full = MediaImporter.downscale(data, maxDimension: MediaImporter.mediaNoteMaxDimension),
                      let thumbnail = MediaImporter.downscale(data, maxDimension: MediaImporter.mediaNoteThumbnailDimension),
                      let image = UIImage(data: full) else { throw PhotoError.unreadable }
                return Picture(full: full, thumbnail: thumbnail, aspect: Double(image.size.width / image.size.height))
            }.value
        case .video(let url):
            let asset = AVURLAsset(url: url)
            guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0 else { throw PhotoError.unreadable }
            guard seconds <= 10.5 else { throw PhotoError.tooLong }
            // MediaImporter takes ownership of the URL. Leave the picker's file alone.
            let copy = URL.temporaryDirectory.appending(path: "\(UUID().uuidString).\(url.pathExtension)")
            try FileManager.default.copyItem(at: url, to: copy)
            defer { try? FileManager.default.removeItem(at: copy) }
            guard case .payload(let video) = try await MediaImporter.makePayload(fromCameraVideoURL: copy),
                  let full = video.data, let poster = video.posterData else { throw PhotoError.unreadable }
            return Picture(full: full, thumbnail: poster, aspect: Double(video.aspectRatio), seconds: seconds)
        }
    }

    /// The files are on this phone before the day can point to them.
    func addPhoto(_ source: PhotoSource, challenge id: UUID, on date: CalendarDay) async throws {
        let session = session
        let picture = try await Self.picture(source)
        guard self.session == session, let userId, let challenge = challenge(id),
              canEdit(date, in: challenge) else { throw CancellationError() }
        let photo = ChallengeDay.Photo(videoSeconds: picture.seconds, aspect: picture.aspect, addedAt: now())
        let before = saved.days[id]?[date]
        let key = Key(id: id, day: date)
        let wasPending = saved.unsentDays.contains(key)
        do {
            try files.write(picture.full, named: photo.filename(false), userId: userId)
            try files.write(picture.thumbnail, named: photo.filename(true), userId: userId)
            var item = day(id, on: date)
            item.photos.append(photo)
            if let task = challenge.tasks(on: date).first(where: { $0.kind == .photo }), !item.isDone(task.id) {
                item.entries[task.id] = .init(isDone: true, byHand: false, target: task.amount,
                                              changedAt: timestamp(after: item.entries[task.id]?.changedAt))
            }
            record(item)
            try writeState(userId)
        } catch {
            saved.days[id]?[date] = before
            if !wasPending { saved.unsentDays.remove(key) }
            files.remove(photo, userId: userId)
            throw PhotoError.notSaved
        }
        revision += 1
        onChange()
        startSending()
    }

    func removePhoto(_ photo: UUID, challenge: UUID, on day: CalendarDay) {
        guard let userId, let removed = self.day(challenge, on: day).photos.first(where: { $0.id == photo }) else { return }
        let key = Key(id: challenge, day: day)
        change(challenge, day) { item, tasks in
            item.removedPhotos.insert(photo)
            item.photos.removeAll { $0.id == photo }
            if item.photos.isEmpty { uncheckPhoto(in: &item, tasks: tasks) }
            queueRemoval(removed, key: key)
        }
        if self.day(challenge, on: day).removedPhotos.contains(photo) { files.remove(removed, userId: userId) }
    }

    private func uncheckPhoto(in item: inout ChallengeDay, tasks: [ChallengeTask]) {
        for task in tasks where task.kind == .photo {
            guard let entry = item.entries[task.id], entry.isDone, !entry.byHand else { continue }
            item.entries[task.id] = .init(isDone: false, byHand: false, changedAt: timestamp(after: entry.changedAt))
        }
    }

    func imageData(_ photo: ChallengeDay.Photo, thumbnail: Bool) async -> Data? {
        let small = thumbnail || photo.videoSeconds != nil
        if let data = await bytes(photo, thumbnail: small) { return data }
        guard small, photo.videoSeconds == nil else { return nil }
        return await bytes(photo, thumbnail: false)
    }

    func videoURL(_ photo: ChallengeDay.Photo) async -> URL? {
        guard let userId, photo.videoSeconds != nil else { return nil }
        let name = photo.filename(false)
        guard let url = files.url(name, userId: userId) else { return nil }
        if FileManager.default.fileExists(atPath: url.path) { return url }
        guard await bytes(photo, thumbnail: false) != nil, FileManager.default.fileExists(atPath: url.path) else { return nil }
        return url
    }

    private func bytes(_ photo: ChallengeDay.Photo, thumbnail: Bool) async -> Data? {
        guard let userId else { return nil }
        let name = photo.filename(thumbnail)
        if let data = files.read(name, userId: userId) { return data }
        let session = session
        guard files.root != nil, let ref = thumbnail ? photo.thumbnail : photo.full,
              ref.path.hasPrefix(userId.uuidString.lowercased() + "/"),
              let url = try? await MediaResolver.shared.signedURL(for: ref), self.session == session,
              let (data, response) = try? await URLSession.shared.data(from: url),
              let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode), !data.isEmpty,
              self.session == session, saved.days.values.contains(where: { days in
                  days.values.contains { $0.photos.contains(where: { $0.id == photo.id }) }
              }) else { return nil }
        try? files.write(data, named: name, userId: userId)
        return data
    }

    /// Record each upload separately. A failed thumbnail shouldn't resend a video.
    private func upload(_ key: Key, userId: UUID, session: Int) async throws -> Bool {
        var uploaded = false
        for photo in day(key.id, on: key.day).photos {
            for small in [false, true] {
                guard self.session == session else { throw CancellationError() }
                guard let current = day(key.id, on: key.day).photos.first(where: { $0.id == photo.id }),
                      (small ? current.thumbnail : current.full) == nil else { continue }
                let name = photo.filename(small)
                guard let media, let data = files.read(name, userId: userId) else { continue }
                let type = small || photo.videoSeconds == nil ? "image/jpeg" : "video/mp4"
                let expected = MediaRef(provider: media.providerId, path: userId.uuidString.lowercased() + "/" + name)
                uploading = (key, expected)
                defer { if self.session == session { uploading = nil } }
                let ref: MediaRef
                do {
                    ref = try await ChallengeRepository.upload(data, type: type, name: name, userId: userId, media: media)
                } catch {
                    log.error("Couldn't upload a challenge photo: \(error.localizedDescription)")
                    continue
                }
                guard self.session == session else { throw CancellationError() }
                var item = day(key.id, on: key.day)
                if let index = item.photos.firstIndex(where: { $0.id == photo.id }) {
                    if small { item.photos[index].thumbnail = ref } else { item.photos[index].full = ref }
                    record(item)
                    uploaded = true
                } else {
                    // Removed while the upload was in flight.
                    saved.removing[expected] = nil
                    saved.removing[ref] = key
                }
                store()
            }
        }
        return uploaded
    }

    // MARK: - Sending

    /// One sender per account. A change made while it waits gets another pass.
    private func startSending() {
        guard sending == nil, let userId, let server,
              !saved.unsent.isEmpty || !saved.unsentDays.isEmpty || !saved.removing.isEmpty else { return }
        let session = session
        sending = Task {
            defer { if self.session == session { sending = nil } }
            repeat {
                let before = revision
                await send(userId: userId, server: server, session: session)
                guard self.session == session, before != revision else { return }
            } while !Task.isCancelled
        }
    }

    func retry() async {
        guard let userId else { return }
        if loadFailed || !saved.early.isEmpty { return await load(userId: userId) }
        let session = session
        await sending?.value
        guard self.session == session else { return }
        startSending()
        await sending?.value
    }

    private func send(userId: UUID, server: ChallengeServer, session: Int) async {
        let days = Dictionary(grouping: saved.unsentDays, by: \.id)
        for id in saved.unsent.union(days.keys) where !saved.incomplete.contains(id) {
            guard self.session == session else { return }
            do {
                try await syncChallenge(id, userId: userId, server: server, session: session)
            } catch {
                log.error("Couldn't send a challenge: \(error.localizedDescription)")
                continue
            }
            for key in days[id] ?? [] {
                guard self.session == session else { return }
                do {
                    // Checks reach the other phone even if the upload fails.
                    if try await sendDay(key, userId: userId, server: server, session: session),
                       try await upload(key, userId: userId, session: session) {
                        _ = try await sendDay(key, userId: userId, server: server, session: session)
                    }
                } catch {
                    log.error("Couldn't send a challenge day: \(error.localizedDescription)")
                }
            }
        }
        guard let media else { return }
        // Keep the remote files until the day no longer points to them.
        for (ref, key) in saved.removing where !saved.unsent.contains(key.id) && !saved.unsentDays.contains(key) {
            guard self.session == session else { return }
            do {
                try await media.delete(ref)
                guard self.session == session else { return }
                saved.removing[ref] = nil
                store()
            } catch {
                log.error("Couldn't remove a challenge photo: \(error.localizedDescription)")
            }
        }
    }

    /// Even a phone with only day edits must learn about a deletion first.
    private func syncChallenge(_ id: UUID, userId: UUID, server: ChallengeServer, session: Int) async throws {
        for _ in 0..<4 {
            guard self.session == session else { return }
            let remote = try await server.challenge(id, userId: userId)
            guard self.session == session, let local = saved.all[id] else { return }
            if let remote, remote.state.id != id { throw URLError(.cannotParseResponse) }
            let joined = remote.map { local.joined(with: $0.state) } ?? local
            if !saved.unsent.contains(id), joined == local { return }
            if saved.unsent.contains(id), remote?.state.deletedAt == nil {
                let written = try await server.save(joined, userId: userId, replacing: remote?.updated_at)
                guard self.session == session else { return }
                guard written else { continue }
            }
            guard saved.all[id] == local else { return }
            saved.all[id] = joined
            if joined != local { updateList() }
            if joined.deletedAt != nil {
                discardDays(id)
                store()
                let rows = try await pages { try await server.days(for: id, userId: userId, range: $0) }
                guard self.session == session else { return }
                guard rows.allSatisfy({ $0.challengeId == id }) else { throw URLError(.cannotParseResponse) }
                for row in rows { queuePhotos(in: row) }
                // Once the rows are gone this may be the only copy of their refs.
                try writeState(userId)
                try await server.deleteDays(for: id, userId: userId)
                guard self.session == session else { return }
            }
            saved.unsent.remove(id)
            store()
            return
        }
    }

    /// Returns whether this phone has files left to upload. An empty ref
    /// alone can mean the picture is still on another phone.
    private func sendDay(_ key: Key, userId: UUID, server: ChallengeServer, session: Int) async throws -> Bool {
        for _ in 0..<4 {
            guard self.session == session else { return false }
            guard saved.unsentDays.contains(key), !saved.unsent.contains(key.id), challenge(key.id) != nil else { return false }
            let remote = try await server.day(key.id, on: key.day, userId: userId)
            guard self.session == session, challenge(key.id) != nil else { return false }
            if let remote, remote.state.challengeId != key.id || remote.state.day != key.day { throw URLError(.cannotParseResponse) }
            guard let local = saved.days[key.id]?[key.day] else { return false }
            let joined = remote.map { merge(local, with: $0.state) } ?? local
            let written = try await server.save(joined, userId: userId, replacing: remote?.updated_at)
            guard self.session == session else { return false }
            guard written else { continue }
            guard challenge(key.id) != nil, day(key.id, on: key.day) == local else { return false }
            saved.days[key.id]?[key.day] = joined
            saved.unsentDays.remove(key)
            if joined != local {
                if let challenge = challenge(key.id), joined.notes != nil {
                    if updatePages(challenge) { revision += 1 }
                }
                onChange()
            }
            let pending = joined.photos.contains { photo in
                (photo.full == nil && files.contains(photo.filename(false), userId: userId)) ||
                (photo.thumbnail == nil && files.contains(photo.filename(true), userId: userId))
            }
            if pending { saved.unsentDays.insert(key) }
            store()
            return pending
        }
        return false
    }

    private func merge(_ local: ChallengeDay, with remote: ChallengeDay) -> ChallengeDay {
        var joined = local.joined(with: remote)
        if let userId {
            // A phone may remove the picture before it learns the uploaded refs.
            let key = Key(id: joined.challengeId, day: joined.day)
            for photo in local.photos + remote.photos where joined.removedPhotos.contains(photo.id) {
                files.remove(photo, userId: userId)
                guard saved.unsentDays.contains(key) else { continue }
                queueRemoval(photo, key: key)
            }
        }
        guard let challenge = challenge(joined.challengeId) else { return joined }
        if joined.notes != nil { ChallengeMatcher.count(in: &joined, for: challenge, at: now()) }
        // Two phones can each remove one of the last two pictures.
        if joined.photos.isEmpty, !joined.removedPhotos.isEmpty {
            uncheckPhoto(in: &joined, tasks: challenge.tasks(on: joined.day))
        }
        return joined
    }

    // MARK: - Loading

    private func pages<Row>(_ fetch: (ClosedRange<Int>) async throws -> [Row]) async throws -> [Row] {
        let session = session
        var rows: [Row] = []
        while true {
            let page = try await fetch(rows.count...(rows.count + 999))
            guard self.session == session else { throw CancellationError() }
            rows += page
            if page.count < 1000 { return rows }
        }
    }

    func load(userId: UUID) async {
        open(for: userId)
        let session = session
        _ = await beginFetch().value
        guard self.session == session else { return }
        await sending?.value
        guard self.session == session else { return }
        startSending()
        await sending?.value
    }

    private var isFresh: Bool {
        guard let fetchedAt, fetching == nil else { return false }
        return (0..<60).contains(now().timeIntervalSince(fetchedAt))
    }

    /// Foreground and startup can arrive together. A fetch also starts the sender.
    func refreshIfNeeded() async {
        if isFresh { startSending() }
        else { _ = await beginFetch().value }
    }

    /// Wait briefly before offering to restart. The fetch can finish after the page opens.
    func prepareForMissedDays() async -> Bool {
        guard server != nil else { return true }
        let session = session
        if !isFresh { _ = beginFetch() }
        let deadline = ContinuousClock.now + .seconds(2)
        while fetching != nil, self.session == session, ContinuousClock.now < deadline {
            do { try await Task.sleep(for: .milliseconds(40)) } catch { return false }
        }
        return self.session == session && !Task.isCancelled && isFresh
    }

    /// Pull to refresh and moving to a new island need a new snapshot.
    func loadLatest() async -> Bool {
        let session = session
        if let fetching { _ = await fetching.value }
        guard self.session == session, !Task.isCancelled else { return false }
        return await beginFetch().value
    }

    private func beginFetch() -> Task<Bool, Never> {
        if let fetching { return fetching }
        let session = session
        let task = Task {
            guard self.session == session else { return false }
            defer { if self.session == session { fetching = nil } }
            return await fetch()
        }
        fetching = task
        return task
    }

    /// Nothing is joined until every page is in, so a day that's missing here
    /// never looks like one that wasn't done.
    private func fetch() async -> Bool {
        guard let server, let userId else { return false }
        let session = session
        var foundChallenges = false
        do {
            let list = try await pages {
                let rows = try await server.challengeRows(userId: userId, range: $0)
                if !rows.isEmpty { foundChallenges = true }
                return rows
            }
            let fetched = try await pages { try await server.dayRows(userId: userId, range: $0) }
            saved.incomplete = Set(list.filter { $0.state == nil }.map(\.id))
            saved.incomplete.formUnion(fetched.filter { $0.state == nil }.map(\.id))
            for row in list {
                guard let remote = row.state else { continue }
                let local = saved.all[remote.id]
                saved.all[remote.id] = local?.joined(with: remote) ?? remote
                if remote.deletedAt != nil, local?.deletedAt == nil && local != nil || opened == remote.id {
                    discardDays(remote.id)
                }
            }
            updateList()
            for row in fetched {
                guard let remote = row.state else { continue }
                if saved.all[remote.challengeId]?.deletedAt != nil {
                    saved.unsent.insert(remote.challengeId)
                    queuePhotos(in: remote)
                    continue
                }
                guard challenge(remote.challengeId) != nil else { continue }
                let local = day(remote.challengeId, on: remote.day)
                let joined = merge(local, with: remote)
                saved.days[remote.challengeId, default: [:]][remote.day] = joined
            }
            // An unreadable local edit may have no server copy yet.
            for key in saved.unsentDays where saved.days[key.id]?[key.day] == nil {
                saved.incomplete.insert(key.id)
            }
            for early in saved.early.values {
                for challenge in challenges where !saved.incomplete.contains(challenge.id)
                    && !early.known.contains(challenge.id) && challenge.createdAt <= early.note.changedAt {
                    // A later edit on another phone wins over this queued copy.
                    let newer = (saved.days[challenge.id] ?? [:]).values.contains {
                        guard let other = $0.notes?[early.note.id] else { return false }
                        return other.changedAt > early.note.changedAt
                    }
                    if !newer, count(early.note, for: challenge) {
                        saved.early[early.note.id]?.known.insert(challenge.id)
                    }
                }
            }
            for challenge in challenges where !saved.incomplete.contains(challenge.id) { updatePages(challenge) }
            if saved.incomplete.isEmpty { saved.early = [:] }
            fetchedAt = now()
            hasLoaded = true
            // The island can't finalize its year from a partial count.
            loadFailed = !saved.incomplete.isEmpty
            store()
            onChange()
            revision += 1
            startSending()
            return !loadFailed
        } catch {
            guard self.session == session else { return false }
            if let error = error as? PostgrestError, error.code == "PGRST205" || error.code == "42P01",
               !foundChallenges, saved.all.isEmpty, saved.days.isEmpty, saved.incomplete.isEmpty {
                // This version can reach a phone before the tables do.
                hasLoaded = true
                loadFailed = false
                fetchedAt = now()
                onChange()
                return true
            }
            fetchedAt = nil
            loadFailed = true
            log.error("Couldn't load challenges: \(error.localizedDescription)")
            return false
        }
    }

    // MARK: - On this iPhone

    func open(for userId: UUID) {
        guard self.userId != userId else { return }
        if self.userId != nil { resetForUserChange() }
        self.userId = userId
        guard let data = files.read("state.plist", userId: userId) else { return }
        do {
            saved = try PropertyListDecoder().decode(Saved.self, from: data)
            if saved.needsBackup {
                try files.setAside(userId)
                store()
            }
            for id in saved.days.keys where saved.all[id]?.deletedAt != nil { discardDays(id) }
            updateList()
        } catch {
            try? files.setAside(userId)
            log.error("Couldn't read challenges: \(error.localizedDescription)")
        }
    }

    private func writeState(_ userId: UUID) throws {
        let data = try PropertyListEncoder().encode(saved)
        try files.write(data, named: "state.plist", userId: userId)
    }

    private func store() {
        guard let userId else { return }
        do { try writeState(userId) }
        catch { log.error("Couldn't save challenges: \(error.localizedDescription)") }
    }

    /// Leave work that hasn't reached the server for this user's next sign-in.
    func resetForUserChange() {
        session += 1
        sending?.cancel()
        sending = nil
        uploading = nil
        rollover?.cancel()
        rollover = nil
        if let userId, !hasUnsent, saved.incomplete.isEmpty, !files.hasSetAside(userId) { files.erase(userId) }
        userId = nil
        saved = Saved()
        challenges = []
        opened = nil
        fetching?.cancel()
        fetching = nil
        fetchedAt = nil
        (hasLoaded, loadFailed) = (false, false)
    }

    func erase(userId: UUID) {
        if self.userId == userId { resetForUserChange() }
        files.erase(userId)
    }

    /// Puts in made-up challenges without saving or sending them.
    func showExample(_ challenge: Challenge, days: [ChallengeDay]) {
        if files.root == nil, server == nil, userId == nil { userId = UUID() }
        saved = Saved()
        saved.all[challenge.id] = challenge
        challenges = [challenge]
        saved.days[challenge.id] = Dictionary(uniqueKeysWithValues: days.map { ($0.day, $0) })
        hasLoaded = true
    }
}

private extension ChallengeDay.Photo {
    func filename(_ thumbnail: Bool) -> String {
        let suffix = thumbnail ? "-thumb.jpg" : (videoSeconds == nil ? ".jpg" : ".mp4")
        return "challenge-" + id.uuidString.lowercased() + suffix
    }
}

/// One state file per person. Pictures live beside it so tapping a task
/// never rewrites them. Tests reopen the same bytes in memory.
final class ChallengeFiles {
    let root: URL?
    private var memory: [UUID: [String: Data]] = [:]

    init(root: URL?) { self.root = root }

    private func folder(_ id: UUID) -> URL? {
        root?.appending(path: id.uuidString.lowercased(), directoryHint: .isDirectory)
    }

    func url(_ name: String, userId: UUID) -> URL? { folder(userId)?.appending(path: name) }

    func contains(_ name: String, userId: UUID) -> Bool {
        guard let url = url(name, userId: userId) else { return memory[userId]?[name] != nil }
        return FileManager.default.fileExists(atPath: url.path)
    }

    func read(_ name: String, userId: UUID) -> Data? {
        guard let url = url(name, userId: userId) else { return memory[userId]?[name] }
        return try? Data(contentsOf: url, options: .mappedIfSafe)
    }

    func write(_ data: Data, named name: String, userId: UUID) throws {
        guard let folder = folder(userId) else {
            memory[userId, default: [:]][name] = data
            return
        }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appending(path: name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    func remove(_ photo: ChallengeDay.Photo, userId: UUID) {
        for name in [photo.filename(false), photo.filename(true)] {
            memory[userId]?[name] = nil
            if let url = url(name, userId: userId) { try? FileManager.default.removeItem(at: url) }
        }
    }

    func setAside(_ userId: UUID) throws {
        let name = "state-\(UUID()).plist"
        if let source = url("state.plist", userId: userId), let backup = url(name, userId: userId) {
            try FileManager.default.moveItem(at: source, to: backup)
        } else {
            let data = memory[userId]?.removeValue(forKey: "state.plist")
            memory[userId]?[name] = data
        }
    }

    /// A file that couldn't be read may be the only copy of something.
    func hasSetAside(_ userId: UUID) -> Bool {
        let names = folder(userId).map { (try? FileManager.default.contentsOfDirectory(atPath: $0.path)) ?? [] }
            ?? Array((memory[userId] ?? [:]).keys)
        return names.contains { $0.hasPrefix("state-") }
    }

    func erase(_ userId: UUID) {
        memory[userId] = nil
        if let folder = folder(userId) { try? FileManager.default.removeItem(at: folder) }
    }
}
