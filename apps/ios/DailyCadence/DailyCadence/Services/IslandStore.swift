import Foundation
import Observation
import OSLog

/// The user's islands, one a year. Like goals, changes are kept in a file on
/// this iPhone and sent from there.
@Observable
final class IslandStore {
    static let shared = IslandStore(root: defaultRoot)

    /// Oldest first. The last one is the one that grows.
    private(set) var islands: [Island] = []
    var current: Island? { islands.last }
    /// Before the first goal or challenge, show the island they will get.
    var shown: Island? { current ?? coming() }
    /// Wait for the island, goals and challenges before promising an empty island.
    var isWaiting: Bool { current == nil && !(hasLoaded && goals().hasLoaded && challenges().hasLoaded) }
    /// Finished with the latest task. Cleared once it's been shown.
    var justBuilt: IslandItem?

    @ObservationIgnored private var unsent: [Int: Int] = [:]
    @ObservationIgnored private var revision = 0
    @ObservationIgnored private var isSending = false
    /// Goes up with every sign-out, so work for the last user can't get in
    /// the way of the next.
    @ObservationIgnored private var session = 0
    /// Unsent years the user changed something on here. Growth isn't in it:
    /// every iPhone works that out from the goals.
    @ObservationIgnored private var edited: Set<Int> = []
    private(set) var userId: UUID?
    /// Asked the server once. If it had an island it's here by now, or it's
    /// joined with this one later.
    private var hasLoaded = false
    private var loadFailed = false

    private let root: URL?
    private let server: IslandServer
    private let goals: () -> GoalStore
    private let challenges: () -> any IslandChallengeSource
    private let queue = DispatchQueue(label: "com.jonsung.DailyCadence.islands", qos: .utility)
    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "IslandStore")

    init(root: URL?, server: IslandServer? = nil, goals: @escaping () -> GoalStore = { .shared },
         challenges: @escaping () -> any IslandChallengeSource = { ChallengeStore.shared }) {
        self.root = root
        self.server = server ?? IslandRepository.shared
        self.goals = goals
        self.challenges = challenges
    }

    private static var defaultRoot: URL? {
        let isPreview = ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1"
        guard !DevFlags.isUnitTesting, !isPreview else { return nil }
        return URL.applicationSupportDirectory.appending(path: "Islands", directoryHint: .isDirectory)
    }

    var hasUnsent: Bool { !unsent.isEmpty }

    // MARK: - Changing

    var activities: [IslandRoutine] { challenges().activities }
    var perWeek: Int { max(1, goals().active.reduce(challenges().weeklyTasks) { $0 + $1.target }) }

    /// Call after either goals or challenges change.
    func refresh(today: CalendarDay = .today) {
        guard let userId else { return }
        let store = goals()
        if islands.isEmpty {
            // Wait for the server's answer: there may be an island already.
            // Goals that wait for another year don't need one yet.
            var island = first(for: userId, today: today)
            let year = island.year
            guard hasLoaded || !store.hasLoaded else { return }
            let growth = Island.ChallengeGrowth(challenges(), island: island)
            guard store.goals.contains(where: { ($0.startsOn?.year ?? year) <= year })
                || (store.hasLoaded && !growth.rows.isEmpty) else { return }
            grow(&island, growth: growth)
            islands = [island]
            save(island)
            return
        }
        guard var island = current else { return }
        let before = island, wasBuilding = island.build?.item
        grow(&island)
        guard island != before else { return }
        if let wasBuilding, island.build == nil { justBuilt = wasBuilding }
        save(island)
    }

    /// Also while loading, and for goals that all wait for next year.
    private func coming(today: CalendarDay = .today) -> Island? {
        let store = goals()
        // A refresh that fails later doesn't take it away.
        guard let userId, hasLoaded || !loadFailed, store.hasLoaded || !store.loadFailed else { return nil }
        guard !challenges().loadFailed || challenges().hasLoaded else { return nil }
        let starts = store.goals.compactMap(\.startsOn) + challenges().challenges.filter { $0.leftAt == nil }.map(\.startsOn)
        return first(for: userId, today: max(today, starts.min() ?? today))
    }

    private func first(for userId: UUID, today: CalendarDay) -> Island {
        let (year, start) = Island.start(on: today)
        return Island(year: year, start: start, name: Self.name(for: userId, year: year), seed: Island.seed(for: userId, year: year))
    }

    private func grow(_ island: inout Island, to end: CalendarDay? = nil, growth: Island.ChallengeGrowth? = nil) {
        guard !island.isFinished else { return }
        let store = goals(), year = island.year, counts = store.counts(from: island.start, to: end)
        // A paused goal, or one for next year, gets a spot once it's going.
        // One that has a spot keeps it.
        let growing = store.goals.filter { goal in
            island.plots.contains { $0.goalId == goal.id } || counts[goal.id, default: 0] > 0
                || (!goal.isPaused && (goal.startsOn?.year ?? year) <= year)
        }
        let tasks = growth ?? Island.ChallengeGrowth(challenges(), island: island, end: end)
        island.update(counts: counts, goals: growing, earlier: islands.last { $0.year < year }?.plots ?? [], challenges: tasks)
    }

    private static func name(for userId: UUID, year: Int) -> String { Island.names[Island.seed(for: userId, year: year) % Island.names.count] }

    func rename(_ name: String) {
        let name = String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(Island.maxNameLength))
        guard !name.isEmpty else { return }
        change { $0.name = name }
    }

    func setLook(_ look: IslandLook) {
        change {
            $0.look = look
            $0.hasLook = true
        }
    }

    func pick(_ item: IslandItem, tint: String) {
        change { $0.pick(item, tint: tint, perWeek: perWeek) }
    }

    func paint(_ item: IslandItem, _ tint: String) { change { $0.paint(item, tint) } }

    /// The tasks so far have been watered on screen.
    func markSeen(_ tasks: Int) {
        guard var island = current, island.seen != min(tasks, island.tasks) else { return }
        island.seen = min(tasks, island.tasks)
        save(island)
    }

    private func change(_ edit: (inout Island) -> Void) {
        guard var island = current else { return }
        edit(&island)
        guard island != current else { return }
        edited.insert(island.year)
        save(island)
    }

    // MARK: - A new year

    /// The year to move on to, once this island's year is over.
    func nextYear(today: CalendarDay = .today) -> Int? {
        guard let current else { return nil }
        if DevFlags.yearIsOver, islands.count == 1 { return current.year + 1 }
        guard today.year > current.year else { return nil }
        return today.year
    }

    /// Fetches the latest goal days, then sails. The old island's count is
    /// final after that, so it can't be made from what this iPhone happened
    /// to have. False, with nothing changed, when they can't be fetched.
    func moveOn(with coming: Set<UUID>, today: CalendarDay? = nil) async -> Bool {
        let store = goals(), userId = userId, known = Set(store.goals.map(\.id))
        guard await challenges().loadLatest(), await store.loadLatest(), challenges().ready, !Task.isCancelled, self.userId == userId else { return false }
        // Added on another iPhone, so nobody chose to leave them behind.
        let new = store.goals.filter { !$0.isPaused && !known.contains($0.id) }.map(\.id)
        sail(with: coming.union(new), today: today ?? .today)
        return true
    }

    /// Leaves this island as it is and starts the next one, with the same
    /// little person. Only the goals in `coming` go on. The others are paused,
    /// with everything done for them kept.
    func sail(with coming: Set<UUID>? = nil, today: CalendarDay = .today) {
        guard challenges().ready, let userId, let next = nextYear(today: today), var old = current, let start = CalendarDay("\(next)-01-01") else { return }
        // Days in the new year belong to the new island.
        let store = goals()
        grow(&old, to: start)
        // Done here in January, before moving on.
        for goal in store.goals where (goal.startsOn?.year ?? 0) > old.year { old.removeEmptyPlot(of: goal.id) }
        for challenge in challenges().challenges where challenge.startsOn >= start && challenge.earlierTries.isEmpty {
            old.removeEmptyPlot(of: challenge.id)
        }
        let earned = old.nextProps
        old.nextProps = nil
        old.isFinished = true
        edited.formUnion([old.year, next])
        save(old)
        // After the old island is finished, so this can't change it.
        if let coming {
            for goal in store.goals where goal.isPaused == coming.contains(goal.id) { store.setPaused(!goal.isPaused, goal.id) }
        }
        var island = Island(year: next, start: start, name: Self.name(for: userId, year: next), seed: Island.seed(for: userId, year: next))
        (island.look, island.hasLook) = (old.look, old.hasLook)
        if let earned { island.props.include(earned) }
        grow(&island)
        islands.append(island)
        save(island)
    }

    // MARK: - Sending and loading

    private func save(_ island: Island) {
        if let index = islands.firstIndex(where: { $0.year == island.year }) { islands[index] = island } else { islands.append(island) }
        islands.sort { $0.year < $1.year }
        revision += 1
        unsent[island.year] = revision
        store()
        Task { await send() }
    }

    /// Sends what's waiting. Each island is one value on the server, so it's
    /// joined with what's there first. Otherwise an iPhone that's behind
    /// would undo what was built on another.
    func send() async {
        guard !isSending, hasUnsent, let userId else { return }
        isSending = true
        let session = session
        defer { if self.session == session { isSending = false } }
        guard let fetched = try? await server.fetchIslands(userId: userId) else {
            log.error("Couldn't check islands before sending")
            return
        }
        guard self.session == session else { return }
        let there = Dictionary(fetched.map { ($0.year, $0) }) { $1 }
        var failed: Set<Int> = []
        while let (year, sent) = unsent.first(where: { !failed.contains($0.key) }) {
            guard let index = islands.firstIndex(where: { $0.year == year }) else {
                unsent[year] = nil
                continue
            }
            if let other = there[year] {
                let island = join(islands[index], other)
                if island != islands[index] { islands[index] = island }
            }
            do {
                try await server.save(islands[index], userId: userId)
                guard self.session == session else { return }
                if unsent[year] == sent {
                    unsent[year] = nil
                    edited.remove(year)
                }
                store()
            } catch {
                guard self.session == session else { return }
                failed.insert(year)
                log.error("Couldn't send island \(year): \(error.localizedDescription)")
            }
        }
    }

    /// What the user changed here wins. If nothing was, the server's copy does.
    private func join(_ mine: Island, _ other: Island) -> Island {
        var island = edited.contains(mine.year) ? mine.joined(with: other) : other.joined(with: mine)
        if island.year == current?.year, goals().hasLoaded { grow(&island) }
        return island
    }

    /// Sends what's waiting, and loads first if that hasn't worked yet.
    func retry() async {
        guard let userId else { return }
        if hasLoaded { await send() } else { await load(userId: userId) }
    }

    /// Fetches the islands, joins them with changes made here, then grows the
    /// current one. Call after goals have loaded.
    func load(userId: UUID) async {
        open(for: userId)
        for _ in 0..<3 {
            let before = revision
            guard let fetched = try? await server.fetchIslands(userId: userId) else {
                log.error("Couldn't load islands")
                if self.userId == userId { loadFailed = true }
                break
            }
            guard self.userId == userId else { return }
            (hasLoaded, loadFailed) = (true, false)
            // Something changed here meanwhile. Ask again.
            guard before == revision, !isSending else {
                await Task.yield()
                continue
            }
            merge(fetched)
            break
        }
        refresh()
        await send()
    }

    private func merge(_ fetched: [Island]) {
        var result: [Int: Island] = [:]
        for island in fetched { result[island.year] = island }
        for island in islands {
            guard let other = result[island.year] else {
                result[island.year] = island
                continue
            }
            if unsent[island.year] != nil {
                result[island.year] = join(island, other)
            } else if !island.challengeMonths.isEmpty || island.props != IslandProps() {
                // An older app can send back the plots without the new fields.
                result[island.year] = other.joined(with: island)
            }
        }
        let sorted = result.values.sorted { $0.year < $1.year }
        guard sorted != islands else { return }
        islands = sorted
        store()
    }

    // MARK: - On this iPhone

    private struct Saved: Codable {
        var islands: [Island]
        var unsent: Set<Int>
        var edited: Set<Int>?
    }

    func open(for userId: UUID) {
        guard self.userId != userId else { return }
        if self.userId != nil { close() }
        self.userId = userId
        queue.sync {}
        guard let file = file(for: userId), let data = try? Data(contentsOf: file) else { return }
        do {
            let saved = try JSONDecoder().decode(Saved.self, from: data)
            islands = saved.islands
            edited = saved.edited ?? []
            for year in saved.unsent {
                revision += 1
                unsent[year] = revision
            }
        } catch {
            log.error("Unreadable islands file: \(error.localizedDescription)")
        }
    }

    func resetForUserChange() {
        if let userId, !hasUnsent { removeFile(of: userId) }
        close()
    }

    /// For account deletion.
    func erase(userId: UUID) {
        if self.userId == userId { close() }
        removeFile(of: userId)
    }

    private func close() {
        userId = nil
        islands = []
        (unsent, edited) = ([:], [])
        justBuilt = nil
        (hasLoaded, loadFailed) = (false, false)
        isSending = false
        session += 1
    }

    /// Blocks until queued file work is done. For tests.
    func flush() { queue.sync {} }

    private func file(for userId: UUID) -> URL? { root?.appending(path: "\(userId.uuidString.lowercased()).json") }

    private func removeFile(of userId: UUID) {
        guard let file = file(for: userId) else { return }
        queue.async { try? FileManager.default.removeItem(at: file) }
    }

    private func store() {
        guard let userId, let root, let file = file(for: userId) else { return }
        do {
            let data = try JSONEncoder().encode(Saved(islands: islands, unsent: Set(unsent.keys), edited: edited))
            queue.async { [log] in
                do {
                    try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
                    try data.write(to: file, options: .atomic)
                } catch {
                    log.error("Couldn't store islands: \(error.localizedDescription)")
                }
            }
        } catch {
            log.error("Couldn't encode islands: \(error.localizedDescription)")
        }
    }
}
