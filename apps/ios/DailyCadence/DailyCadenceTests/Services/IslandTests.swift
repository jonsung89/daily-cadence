import Foundation
import RealityKit
import simd
import Testing
@testable import DailyCadence

private func goal(_ name: String, _ color: GoalColor = .clay, perWeek: Int = 3) -> Goal {
    Goal(name: name, color: color, timesPerWeek: perWeek)
}

private func island() -> Island { Island(year: 2027, start: CalendarDay("2027-01-01")!, name: "Clover", seed: 7) }

@MainActor
struct IslandTests {
    @Test func everyTaskAddsAFlowerAndAPiece() {
        let run = goal("Run"), read = goal("Read", .dusk)
        var island = island()
        island.update(counts: [:], goals: [run, read])
        island.pick(.bench, tint: "#5a7b6d", perWeek: 3)
        #expect(island.build?.needed == 5)
        island.update(counts: [run.id: 2, read.id: 1], goals: [run, read])
        #expect(island.order == [0, 0, 1])
        #expect(island.plots.map(\.tasks) == [2, 1])
        #expect(island.progress == 3)
        #expect(island.scene.order.count == 3)
    }

    @Test func growsWithoutABuild() {
        let run = goal("Run")
        var island = island()
        island.update(counts: [run.id: 30], goals: [run])
        #expect(island.tasks == 30)
        // Its own tree, and one more for the first 25.
        #expect(island.treeCount == 2)
        #expect(island.built.isEmpty && island.build == nil)
    }

    @Test func finishesABuildAndKeepsItAfterUnchecking() {
        let run = goal("Run")
        var island = island()
        island.update(counts: [:], goals: [run])
        island.pick(.fire, tint: "", perWeek: 3)
        island.update(counts: [run.id: 5], goals: [run])
        #expect(island.has(.fire) && island.build == nil)
        island.update(counts: [run.id: 4], goals: [run])
        #expect(island.has(.fire))
        #expect(island.tasks == 4)
        // The next small one is full size.
        #expect(island.needed(.bench, perWeek: 3) == 8)
    }

    @Test func changingTheBuildKeepsWhatWasDone() {
        let run = goal("Run")
        var island = island()
        island.update(counts: [:], goals: [run])
        island.pick(.bench, tint: "", perWeek: 3)
        island.update(counts: [run.id: 3], goals: [run])
        island.pick(.fire, tint: "", perWeek: 3)
        #expect(island.progress == 3)
        // Never finished just by switching.
        island.update(counts: [run.id: 4], goals: [run])
        island.pick(.bench, tint: "", perWeek: 3)
        #expect(island.progress == 4 && !island.has(.bench))
    }

    @Test func aDeletedGoalKeepsItsTree() {
        let run = goal("Run"), read = goal("Read", .dusk)
        var island = island()
        island.update(counts: [run.id: 3, read.id: 2], goals: [run, read])
        island.update(counts: [read.id: 4], goals: [read])
        #expect(island.plots.map(\.tasks) == [3, 4])
    }

    @Test func aGoalDeletedBeforeTheIslandBeganStillGrowsIt() {
        let run = goal("Run"), read = goal("Read", .dusk)
        var old = island()
        old.update(counts: [run.id: 3, read.id: 1], goals: [run, read])
        var new = island()
        new.update(counts: [run.id: 2, read.id: 1], goals: [read], earlier: old.plots)
        #expect(new.tasks == 3 && new.plots.map(\.goalId) == [read.id, run.id])
        #expect(new.plots[1].flower == old.plots[0].flower && new.plots[1].fruit == old.plots[0].fruit)
    }

    @Test func uncheckingTakesBackTheLatestFlowerOfThatGoal() {
        let run = goal("Run"), read = goal("Read", .dusk)
        var island = island()
        island.update(counts: [run.id: 1], goals: [run, read])
        island.update(counts: [run.id: 1, read.id: 1], goals: [run, read])
        island.update(counts: [run.id: 2, read.id: 1], goals: [run, read])
        island.update(counts: [run.id: 1, read.id: 1], goals: [run, read])
        #expect(island.order == [0, 1])
    }

    @Test func goalsWithTheSameColorGetDifferentFlowers() {
        let goals = (0..<4).map { goal("Goal \($0)", .clay) }
        var island = island()
        island.update(counts: [:], goals: goals)
        #expect(Set(island.plots.map(\.flower)).count == 4)
    }

    @Test func showsNewTasksAfterTheOldOnes() {
        let run = goal("Run"), read = goal("Read", .dusk)
        var island = island()
        island.update(counts: [run.id: 4], goals: [run, read])
        island.seen = 4
        island.update(counts: [run.id: 4, read.id: 2], goals: [run, read])
        #expect(island.thirsty == [1])
        #expect(island.sceneBeforeNew.plots.map(\.tasks) == [4, 0])
        #expect(island.scene.plots.map(\.tasks) == [4, 2])
    }

    @Test func survivesSomethingItDoesNotKnow() throws {
        var island = island()
        island.update(counts: [:], goals: [goal("Run")])
        island.built = [.init(item: .bench, tint: "#fff")]
        var text = String(decoding: try JSONEncoder().encode(island), as: UTF8.self)
        text = text.replacingOccurrences(of: "\"built\":[", with: "\"built\":[{\"item\":\"submarine\",\"tint\":\"\"},")
        let read = try JSONDecoder().decode(Island.self, from: Data(text.utf8))
        #expect(read.built.map(\.item) == [.bench])
        #expect(read.name == "Clover")
    }

    @Test func joiningLosesNothingBuilt() {
        var a = island(), b = island()
        a.built = [.init(item: .bench, tint: "")]
        b.built = [.init(item: .fire, tint: "")]
        (b.hasLook, b.look.hair, b.name) = (true, .bob, "Peach")
        let joined = a.joined(with: b)
        #expect(joined.builtItems == [.bench, .fire])
        #expect(joined.look.hair == .bob && joined.name == "Peach")
    }

    @Test func aFinishedYearKeepsItsCount() {
        let run = goal("Run")
        var finished = island(), behind = island()
        finished.update(counts: [run.id: 1], goals: [run])
        finished.isFinished = true
        behind.update(counts: [run.id: 2], goals: [run])
        behind.seen = 2
        for joined in [finished.joined(with: behind), behind.joined(with: finished)] {
            #expect(joined.tasks == 1 && joined.plots.map(\.tasks) == [1])
            #expect(joined.isFinished && joined.seen <= 1)
        }
    }

    @Test func decemberStartsNextYearsIsland() {
        #expect(Island.start(on: CalendarDay("2026-12-30")!).year == 2027)
        #expect(Island.start(on: CalendarDay("2026-12-30")!).start.string == "2026-12-01")
        #expect(Island.start(on: CalendarDay("2027-06-15")!).year == 2027)
    }

    @Test func stagesOpenAfterFour() {
        #expect(IslandItem.stage(built: []) == 0)
        #expect(IslandItem.stage(built: Set(IslandItem.stages[0].items.prefix(3))) == 0)
        #expect(IslandItem.stage(built: Set(IslandItem.stages[0].items.prefix(4))) == 1)
        #expect(IslandItem.stage(built: Set(IslandItem.allCases)) == IslandItem.stages.count - 1)
        // Everything can be built.
        #expect(Set(IslandItem.stages.flatMap(\.items)) == Set(IslandItem.allCases))
    }
}

final class FakeIslandServer: IslandServer {
    var stored: [Int: Island] = [:]
    var isDown = false

    func save(_ island: Island, userId: UUID) async throws {
        if isDown { throw URLError(.notConnectedToInternet) }
        stored[island.year] = island
    }

    func fetchIslands(userId: UUID) async throws -> [Island] {
        if isDown { throw URLError(.notConnectedToInternet) }
        return stored.values.sorted { $0.year < $1.year }
    }
}

final class NoGoalServer: GoalServer {
    func save(_ goal: Goal, userId: UUID) async throws {}
    func save(_ completion: GoalCompletion, userId: UUID) async throws {}
    func remove(_ goalId: UUID, day: CalendarDay, userId: UUID) async throws {}
    var goals: [Goal] = []
    var months: [GoalMonth] = []
    var isDown = false
    func fetchGoals(userId: UUID) async throws -> [Goal] {
        if isDown { throw URLError(.notConnectedToInternet) }
        return goals
    }
    func fetchCompletions(userId: UUID, from start: CalendarDay, to end: CalendarDay?) async throws -> [GoalCompletion] { [] }
    func fetchMonths(userId: UUID) async throws -> [GoalMonth] { months }
}

@MainActor
struct IslandStoreTests {
    private let user = UUID()
    private let root = URL.temporaryDirectory.appending(path: "IslandStoreTests-\(UUID().uuidString)")
    private let server = FakeIslandServer()

    private func make() -> (IslandStore, GoalStore) {
        let goals = GoalStore(root: nil, server: NoGoalServer())
        goals.open(for: user)
        let store = IslandStore(root: root, server: server, goals: { goals }, challenges: { IslandTestChallenges() })
        store.open(for: user)
        return (store, goals)
    }

    @Test func appearsWithTheFirstGoalAndGrows() async {
        let (store, goals) = make()
        await store.load(userId: user)
        #expect(store.current == nil)
        let run = goal("Run")
        goals.save(run)
        store.refresh()
        #expect(store.current?.plots.count == 1)
        goals.checkOff(run.id, on: .today)
        store.refresh()
        #expect(store.current?.tasks == 1)
        goals.uncheck(run.id, on: .today)
        store.refresh()
        #expect(store.current?.tasks == 0)
    }

    /// Without a goal there's an island to look at, and it's the one they get.
    @Test func showsTheIslandBeforeTheFirstGoalWithoutSavingIt() async throws {
        let (store, goals) = make()
        #expect(store.shown != nil && store.isWaiting, "Its place is kept until it's known whether there's one already")
        await goals.load(userId: user)
        await store.load(userId: user)
        #expect(!store.isWaiting)
        let coming = try #require(store.shown)
        #expect(store.current == nil && !store.hasUnsent && server.stored.isEmpty)
        goals.save(goal("Run"))
        store.refresh()
        #expect(store.shown == store.current)
        #expect(store.current?.name == coming.name && store.current?.seed == coming.seed && store.current?.year == coming.year)
    }

    /// There may be one already, so nothing is promised without an answer.
    @Test func showsNoIslandWhenItCouldNotLoad() async {
        let (store, goals) = make()
        await goals.load(userId: user)
        server.isDown = true
        await store.load(userId: user)
        #expect(store.shown == nil)
        server.isDown = false
        await store.retry()
        #expect(store.shown != nil && !store.isWaiting)
    }

    @Test func aFailedRefreshDoesNotTakeTheIslandAway() async {
        let goalServer = NoGoalServer(), goals = GoalStore(root: nil, server: goalServer)
        goals.open(for: user)
        let store = IslandStore(root: root, server: server, goals: { goals }, challenges: { IslandTestChallenges() })
        await goals.load(userId: user)
        await store.load(userId: user)
        goalServer.isDown = true
        await goals.load(userId: user)
        #expect(goals.loadFailed && store.shown != nil && !store.isWaiting)
    }

    /// Goals come first, then islands. Its place is kept in between.
    @Test func keepsItsPlaceUntilTheirIslandIsHere() async {
        let goalServer = NoGoalServer(), goals = GoalStore(root: nil, server: goalServer)
        goalServer.goals = [goal("Run")]
        server.stored = [2027: island()]
        goals.open(for: user)
        let store = IslandStore(root: root, server: server, goals: { goals }, challenges: { IslandTestChallenges() })
        store.open(for: user)
        await goals.load(userId: user)
        store.refresh()
        #expect(store.shown != nil && store.isWaiting && store.current == nil)
        await store.load(userId: user)
        #expect(store.current != nil && !store.isWaiting)
    }

    /// Picked in fall, to start on January 1.
    @Test func aGoalForNextYearShowsNextYearsIsland() async {
        let (store, goals) = make()
        await goals.load(userId: user)
        await store.load(userId: user)
        var run = goal("Run")
        let year = CalendarDay.today.year + 2
        run.startsOn = CalendarDay("\(year)-01-01")
        goals.save(run)
        store.refresh()
        #expect(store.current == nil && store.shown?.year == year)
    }

    /// The page can be up before it's known who's signed in.
    @Test func theIslandAppearsOnceSomeoneIsSignedIn() async {
        let goals = GoalStore(root: nil, server: NoGoalServer())
        let store = IslandStore(root: root, server: server, goals: { goals }, challenges: { IslandTestChallenges() })
        await confirmation { changed in
            withObservationTracking { #expect(store.shown == nil) } onChange: { changed() }
            goals.open(for: user)
            store.open(for: user)
        }
        #expect(store.shown != nil)
    }

    @Test func keepsChangesMadeOffline() async {
        let (store, goals) = make()
        server.isDown = true
        await store.load(userId: user)
        goals.save(goal("Run"))
        store.refresh()
        store.setLook(.surprise())
        store.pick(.bench, tint: "")
        let made = store.current
        store.flush()
        // The app starts again.
        let (again, _) = make()
        #expect(again.current == made)
        #expect(again.hasUnsent)
        server.isDown = false
        await again.send()
        #expect(!again.hasUnsent)
        #expect(server.stored[made!.year] == made)
    }

    @Test func takesTheIslandFromAnotherPhone() async {
        var other = island()
        other.built = [.init(item: .bench, tint: "")]
        other.hasLook = true
        server.stored = [2027: other]
        let (store, _) = make()
        await store.load(userId: user)
        #expect(store.current == other)
        #expect(!store.hasUnsent)
    }

    /// Built on one iPhone while another still has an older copy.
    @Test func anIPhoneThatIsBehindDoesNotUndoTheOther() async throws {
        let (behind, goals) = make()
        await behind.load(userId: user)
        let run = goal("Run")
        goals.save(run)
        behind.refresh()
        await behind.send()
        var ahead = try #require(behind.current)
        ahead.built = [.init(item: .bench, tint: "")]
        ahead.pick(.fire, tint: "", perWeek: 3)
        (ahead.name, ahead.look, ahead.hasLook) = ("Renamed", .surprise(), true)
        server.stored[ahead.year] = ahead

        goals.checkOff(run.id, on: .today)
        behind.refresh()
        for _ in 0..<50 where behind.hasUnsent { await behind.send(); await Task.yield() }
        for island in [server.stored[ahead.year], behind.current] {
            #expect(island?.has(.bench) == true && island?.build?.item == .fire)
            #expect(island?.name == "Renamed" && island?.look == ahead.look && island?.tasks == 1)
        }
        // What's changed here still wins.
        behind.rename("Mine")
        for _ in 0..<50 where behind.hasUnsent { await behind.send(); await Task.yield() }
        #expect(server.stored[ahead.year]?.name == "Mine" && server.stored[ahead.year]?.has(.bench) == true)
    }

    @Test func aNewPhoneThatStartsOfflineJoinsTheOldIsland() async {
        let (store, goals) = make()
        server.isDown = true
        await store.load(userId: user)
        goals.save(goal("Run"))
        store.refresh()
        var old = store.current!
        old.built = [.init(item: .bench, tint: "")]
        server.stored = [old.year: old]
        server.isDown = false
        await store.retry()
        #expect(store.current?.has(.bench) == true && server.stored[old.year]?.has(.bench) == true)
    }

    @Test func tellsWhenSomethingIsFinished() async {
        let (store, goals) = make()
        await store.load(userId: user)
        let run = goal("Run")
        goals.save(run)
        store.refresh()
        store.pick(.bench, tint: "")
        // All today, because days ahead can't be checked off.
        for goal in [run] + (1..<5).map({ goal("Goal \($0)") }) {
            goals.save(goal)
            goals.checkOff(goal.id, on: .today)
            store.refresh()
        }
        #expect(store.justBuilt == .bench)
        #expect(store.current?.has(.bench) == true)
    }

    @Test func sailsToANewYearAndKeepsTheOldIsland() async {
        let (store, goals) = make()
        await store.load(userId: user)
        goals.save(goal("Run"))
        store.refresh(today: CalendarDay("2026-06-01")!)
        store.setLook(.surprise())
        let old = store.current!
        #expect(store.nextYear(today: CalendarDay("2026-12-31")!) == nil)
        store.sail(today: CalendarDay("2026-12-31")!)
        #expect(store.islands.count == 1)
        store.sail(today: CalendarDay("2027-01-01")!)
        #expect(store.islands.map(\.year) == [2026, 2027])
        #expect(store.islands[0].isFinished)
        #expect(store.current?.look == old.look && store.current?.hasLook == true)
        #expect(store.current?.built.isEmpty == true)
    }

    /// Days done on another iPhone since this one last looked.
    @Test func movingOnCountsTheLatestDaysFirst() async {
        let goalServer = NoGoalServer(), run = goal("Run"), read = goal("Read"), draw = goal("Draw")
        // Long enough ago that only the month's count is fetched.
        let old = CalendarDay.today.year - 1, june = CalendarDay("\(old)-06-01")!, january = CalendarDay("\(old + 1)-01-01")!
        goalServer.goals = [run, read]
        goalServer.months = [GoalMonth(goalId: run.id, month: june, daysDone: 2)]
        let goals = GoalStore(root: nil, server: goalServer)
        let store = IslandStore(root: root, server: server, goals: { goals }, challenges: { IslandTestChallenges() })
        await goals.load(userId: user)
        store.open(for: user)
        server.stored[old] = Island(year: old, start: CalendarDay("\(old)-01-01")!, name: "Clover", seed: 7)
        await store.load(userId: user)
        #expect(store.current?.tasks == 2)

        goalServer.goals.append(draw)
        goalServer.months = [GoalMonth(goalId: run.id, month: june, daysDone: 5)]
        goalServer.isDown = true
        #expect(await !store.moveOn(with: [run.id], today: january))
        #expect(store.islands.count == 1 && !store.islands[0].isFinished && goals.paused.isEmpty)
        goalServer.isDown = false
        #expect(await store.moveOn(with: [run.id], today: january))
        #expect(store.islands[0].isFinished && store.islands[0].tasks == 5)
        #expect(goals.paused.map(\.id) == [read.id], "Nobody chose to leave the new one behind")
        #expect(Set(store.current!.plots.map(\.goalId)) == [run.id, draw.id])
    }

    @Test func onlyTheChosenGoalsGoOnToTheNewYear() async {
        let (store, goals) = make()
        await store.load(userId: user)
        let run = goal("Run"), read = goal("Read"), rest = goal("Rest"), draw = goal("Draw")
        for goal in [run, read, rest, draw] { goals.save(goal) }
        goals.setPaused(true, rest.id)
        goals.setPaused(true, draw.id)
        store.refresh(today: CalendarDay("2026-06-01")!)
        store.sail(with: [run.id, rest.id], today: CalendarDay("2026-12-31")!)
        #expect(goals.active.count == 2, "Nothing is paused before the year is over")
        store.sail(with: [run.id, rest.id], today: CalendarDay("2027-01-01")!)
        #expect(Set(goals.active.map(\.id)) == [run.id, rest.id])
        #expect(Set(store.current!.plots.map(\.goalId)) == [run.id, rest.id])
        // One that comes back later gets its spot then.
        goals.setPaused(false, read.id)
        store.refresh(today: CalendarDay("2027-02-01")!)
        #expect(store.current?.plots.count == 3)
        #expect(Set(store.islands[0].plots.map(\.goalId)) == [run.id, read.id])
    }

    @Test func aGoalForNextYearGrowsOnTheNextIsland() async {
        let (store, goals) = make()
        await store.load(userId: user)
        // This year stands in for the new one, so its days can be done.
        let january = CalendarDay("\(CalendarDay.today.year)-01-01")!
        var read = goal("Read")
        read.startsOn = january
        goals.save(read)
        store.refresh(today: january.adding(-60))
        #expect(store.current == nil, "An island for a goal that hasn't begun would end up empty")
        let run = goal("Run")
        goals.save(run)
        store.refresh(today: january.adding(-60))
        #expect(store.current?.plots.map(\.goalId) == [run.id])
        // Done in January, before moving on.
        goals.checkOff(read.id, on: january)
        store.refresh(today: january)
        #expect(store.current?.tasks == 1)
        store.sail(today: january)
        #expect(store.islands[0].plots.map(\.goalId) == [run.id] && store.islands[0].tasks == 0)
        #expect(store.current?.plots.first { $0.goalId == read.id }?.tasks == 1)
    }

    @Test func takingBackASpotKeepsTheOthersInOrder() {
        let run = goal("Run"), read = goal("Read"), walk = goal("Walk")
        var island = island()
        island.update(counts: [run.id: 1, walk.id: 2], goals: [run, read, walk])
        island.removeEmptyPlot(of: read.id)
        island.removeEmptyPlot(of: walk.id)
        #expect(island.plots.map(\.goalId) == [run.id, walk.id] && island.order.sorted() == [0, 1, 1])
    }

    @Test func aGoalDeletedInJanuaryCountsForTheNewYearOnly() async {
        let (store, goals) = make()
        await store.load(userId: user)
        // This year stands in for the new one, so its days can be done.
        let today = CalendarDay.today, january = CalendarDay("\(today.year)-01-01")!
        let run = goal("Run")
        goals.save(run)
        store.refresh(today: january.adding(-60))
        goals.checkOff(run.id, on: january.adding(-3))
        goals.checkOff(run.id, on: january)
        store.refresh(today: january)
        #expect(store.current?.tasks == 2)
        goals.delete(run.id)
        store.refresh(today: january)
        store.sail(today: january)
        #expect(store.islands.map(\.year) == [today.year - 1, today.year])
        #expect(store.islands.map(\.tasks) == [1, 1])
        #expect(store.islands[1].plots.first?.flower == store.islands[0].plots.first?.flower)
    }

    @Test func forgetsEverythingWhenTheAccountIsDeleted() async {
        let (store, goals) = make()
        await store.load(userId: user)
        goals.save(goal("Run"))
        store.refresh()
        store.erase(userId: user)
        store.flush()
        #expect(store.current == nil)
        #expect(!FileManager.default.fileExists(atPath: root.appending(path: "\(user.uuidString.lowercased()).json").path()))
    }
}

@MainActor
struct YearReviewTests {
    @Test func addsUpTheYear() {
        let run = goal("Run"), read = goal("Read", .dusk)
        var island = Island(year: 2027, start: CalendarDay("2026-12-01")!, name: "Clover", seed: 7)
        island.update(counts: [run.id: 5, read.id: 9], goals: [run, read])
        let monthly: [UUID: [CalendarDay: Int]] = [
            run.id: [CalendarDay("2026-12-01")!: 2, CalendarDay("2027-05-01")!: 3], read.id: [CalendarDay("2027-05-01")!: 9],
        ]
        let review = YearReview(island: island, monthly: monthly, goals: [read])
        #expect(review.lines.map(\.total) == [9, 5])
        #expect(review.lines[1].goal == nil)
        #expect(review.lines[1].months[0] == 2)
        #expect(review.total == 14)
        #expect(review.fullestMonth == 5)
    }

    @Test func findsAFavoriteDayOnlyWhenThereIsOne() {
        let store = GoalStore(root: nil, server: NoGoalServer())
        store.open(for: UUID())
        let run = goal("Run"), read = goal("Read")
        store.save(run)
        store.save(read)
        // 2026-09-01 is a Tuesday.
        let tuesday = CalendarDay("2026-09-01")!
        for week in 0..<8 {
            store.checkOff(run.id, on: tuesday.adding(week * 7))
            for day in [0, 2, 4] { store.checkOff(read.id, on: tuesday.adding(week * 7 + day)) }
        }
        #expect(store.favoriteWeekday(run.id) == 3)
        #expect(store.favoriteWeekday(read.id) == nil)
        #expect(store.quietSince(run, today: tuesday.adding(49 + 9)) == nil)
        #expect(store.quietSince(run, today: tuesday.adding(49 + 10)) == tuesday.adding(49))

        var never = goal("Draw")
        never.createdAt = tuesday.date()
        store.save(never)
        #expect(store.quietSince(never, today: tuesday.adding(9)) == nil)
        #expect(store.quietSince(never, today: tuesday.adding(10)) == tuesday)
    }
}

/// The kittens and the little person, played forward without drawing.
@MainActor
struct IslandCatsTests {
    private func world(_ weather: IslandSky.Weather = .sunny, hour: Float = 14) async -> IslandWorld {
        let world = IslandWorld()
        var scene = IslandScene()
        (scene.sky.weather, scene.sky.hour) = (weather, hour)
        await world.show(scene, animated: false)
        return world
    }

    private func play(_ world: IslandWorld, seconds: Float, until isDone: () -> Bool = { false }) -> Bool {
        for _ in 0..<Int(seconds * 30) {
            world.update(1 / 30)
            if isDone() { return true }
        }
        return false
    }

    @Test func oneNapsOnABellyWhileSomeoneReads() async throws {
        let world = await world(), life = try #require(world.life), cats = try #require(world.cats)
        life.start(.grassReading)
        func isOnBelly() -> Bool { life.isLying && IslandKitten.allCases.contains { simd_distance(cats.spot(of: $0), life.belly) < 0.25 } }
        #expect(play(world, seconds: 20, until: isOnBelly))
        // And it gets off again when they stand up.
        #expect(play(world, seconds: 40) { !life.isLying && !cats.doing.contains(.belly) })
    }

    @Test func climbsTheRoofAndComesBackDown() async throws {
        let world = await world(), cats = try #require(world.cats)
        cats.start(.roof, for: .tabby)
        #expect(play(world, seconds: 25) { cats.spot(of: .tabby).y > 2.8 })
        #expect(play(world, seconds: 60) { cats.spot(of: .tabby).y < 1 })
    }

    /// Ten minutes in each kind of weather: no getting stuck, no walking
    /// through the house or into the sea.
    @Test(arguments: [(IslandSky.Weather.sunny, Float(14)), (.rain, 14), (.snow, 21)])
    func neverGetStuckOrLost(_ weather: IslandSky.Weather, _ hour: Float) async throws {
        let world = await world(weather, hour: hour), cats = try #require(world.cats)
        var seen: Set<IslandCats.Doing> = [], since: [Float] = [0, 0], before = cats.doing, longest: Float = 0, farthest = -Float.infinity, isIndoors = false
        for _ in 0..<(600 * 30) {
            world.update(1 / 30)
            for (i, kitten) in IslandKitten.allCases.enumerated() {
                let doing = cats.doing[i], at = cats.spot(of: kitten)
                seen.insert(doing)
                since[i] = doing == before[i] ? since[i] + 1 / 30 : 0
                longest = max(longest, since[i])
                farthest = max(farthest, IslandLand.shore(at.x, at.z, IslandLand.main))
                let local = IslandHome.turned.inverse.act(at - IslandHome.at) / IslandHome.scale
                isIndoors = isIndoors || (abs(local.x) < 0.95 && abs(local.z) < 0.7 && local.y < 1)
            }
            before = cats.doing
        }
        #expect(farthest < -0.1)
        #expect(!isIndoors)
        #expect(longest < 90)
        #expect(seen.count >= 6)
        if weather == .rain { #expect(!seen.contains(.roof)) }
    }

    @Test func holdStillWhenMotionIsReduced() async throws {
        let world = await world(), cats = try #require(world.cats)
        world.isStill = true
        world.update(1 / 30)
        let at = cats.spot(of: .black)
        _ = play(world, seconds: 20)
        #expect(cats.spot(of: .black) == at)
    }
}

@MainActor
struct IslandHandsTests {
    private let camera = IslandCamera(), hands: IslandHands
    private let size = CGSize(width: 400, height: 800)

    init() {
        hands = IslandHands(camera: camera)
        hands.size = size
        camera.aspect = 0.5
        camera.look(.home, animated: false)
    }

    private func ground(_ x: CGFloat, _ y: CGFloat) throws -> Vec3 {
        try #require(camera.ground(under: IslandView.point(CGPoint(x: x, y: y), in: size)))
    }

    private func drag(_ from: [CGPoint], _ to: [CGPoint], steps: Int = 20) {
        hands.changed(to: from, at: 0)
        for step in 1...steps {
            let t = CGFloat(step) / CGFloat(steps)
            hands.moved(to: zip(from, to).map { CGPoint(x: $0.x + ($1.x - $0.x) * t, y: $0.y + ($1.y - $0.y) * t) }, at: Double(step) / 60)
        }
    }

    @Test func theGroundStaysUnderOneFinger() throws {
        // It starts moving after a few points, from where the finger is then.
        hands.changed(to: [CGPoint(x: 200, y: 500)], at: 0)
        hands.moved(to: [CGPoint(x: 210, y: 500)], at: 0.02)
        let grip = try ground(210, 500)
        for x in stride(from: 215, through: 260, by: 5) { hands.moved(to: [CGPoint(x: CGFloat(x), y: 500 + CGFloat(x - 210) / 2)], at: Double(x) / 100) }
        #expect(simd_distance(grip, try ground(260, 525)) < 0.05)
        #expect(hands.pair == .undecided)
    }

    @Test func aPinchZoomsAroundTheFingers() throws {
        let before = camera.entity.position, spot = try ground(200, 480)
        drag([CGPoint(x: 170, y: 480), CGPoint(x: 230, y: 480)], [CGPoint(x: 100, y: 480), CGPoint(x: 300, y: 480)])
        #expect(hands.pair == .pinch && camera.zoom > 2)
        #expect(simd_distance(spot, try ground(200, 480)) < 0.05)
        #expect(simd_distance(camera.entity.position, before) > 5)
        // As far out as the whole island, and no farther.
        for _ in 0..<6 {
            hands.changed(to: [], at: 1)
            drag([CGPoint(x: 50, y: 480), CGPoint(x: 350, y: 480)], [CGPoint(x: 190, y: 480), CGPoint(x: 210, y: 480)])
        }
        #expect(camera.zoom < 1 && camera.zoom > 0.3)
    }

    @Test func twoFingersSwipedTurnItWithoutZooming() {
        let before = camera.entity.position
        drag([CGPoint(x: 100, y: 400), CGPoint(x: 160, y: 420)], [CGPoint(x: 260, y: 400), CGPoint(x: 320, y: 420)])
        #expect(hands.pair == .swipe && camera.zoom == 1)
        // The near side goes right with the fingers, so it's seen from the left.
        #expect(camera.entity.position.x < before.x - 5)
    }

    @Test func aTwistTurnsIt() {
        let before = camera.entity.position
        drag([CGPoint(x: 200, y: 340), CGPoint(x: 200, y: 460)], [CGPoint(x: 260, y: 350), CGPoint(x: 140, y: 450)])
        #expect(hands.pair == .pinch)
        #expect(camera.entity.position.x > before.x + 2)
    }

    @Test func aTapIsNotAMove() {
        var taps = 0, moves = 0
        hands.onTap = { _ in taps += 1 }
        hands.onMove = { moves += 1 }
        hands.changed(to: [CGPoint(x: 200, y: 400)], at: 0)
        hands.moved(to: [CGPoint(x: 203, y: 402)], at: 0.05)
        hands.changed(to: [], at: 0.1)
        #expect(taps == 1 && moves == 0)
        // Neither is lifting two fingers.
        hands.changed(to: [CGPoint(x: 200, y: 400), CGPoint(x: 250, y: 400)], at: 1)
        hands.changed(to: [CGPoint(x: 200, y: 400)], at: 1.05)
        hands.changed(to: [], at: 1.1)
        #expect(taps == 1)
    }

    @Test func aTouchTheSystemTakesAwayIsNothing() {
        var taps = 0
        hands.onTap = { _ in taps += 1 }
        hands.changed(to: [CGPoint(x: 200, y: 400)], at: 0)
        hands.changed(to: [], at: 0.1, isCancelled: true)
        #expect(taps == 0)
    }

    @Test func aFlickGlidesUnlessThingsStayStill() {
        for isStill in [false, true] {
            camera.look(.home, animated: false)
            drag([CGPoint(x: 100, y: 500)], [CGPoint(x: 300, y: 500)])
            let before = camera.entity.position
            hands.changed(to: [], at: 20.0 / 60 + 0.01)
            for _ in 0..<30 { camera.update(1 / 60, time: 0, isStill: isStill) }
            #expect((simd_distance(camera.entity.position, before) > 0.3) == !isStill)
        }
    }

    @Test func twoFingersUpAndDownTiltItWithinLimits() {
        for (from, to) in [(100.0, 700.0), (700.0, 100.0)] {
            for _ in 0..<4 {
                hands.changed(to: [], at: 1)
                drag([CGPoint(x: 150, y: from), CGPoint(x: 250, y: from)], [CGPoint(x: 150, y: to), CGPoint(x: 250, y: to)])
                #expect(hands.pair == .swipe)
            }
            // Never under the grass, and never upside down.
            let up = camera.entity.orientation.act([0, 1, 0]).y
            #expect(camera.entity.position.y > 0.6 && up > 0.25)
        }
    }

    /// One finger turns the person around while they're being dressed.
    @Test func dressingOnlyTurns() {
        camera.look(.person, animated: false)
        hands.onlyTurns = true
        let before = camera.entity.position
        drag([CGPoint(x: 100, y: 300)], [CGPoint(x: 300, y: 300)])
        #expect(simd_distance(camera.entity.position, before) > 0.5 && !camera.isTaken && camera.zoom == 1)
    }

    /// Lying down, their head is far from where they stood.
    @Test func followsAllOfSomeoneLyingDown() async throws {
        let world = IslandWorld()
        await world.show(IslandScene(), animated: false)
        let life = try #require(world.life)
        life.start(.sunbathing)
        camera.follow { (life.middle, 1) }
        var tries = 0
        while !life.isLying, tries < 3600 { world.update(1 / 30); tries += 1 }
        try #require(life.isLying)
        for _ in 0..<120 { world.update(1 / 60); camera.update(1 / 60, time: 0, isStill: true) }
        let head = try #require(camera.screen(life.head.convert(position: [0, 0.39, 0], to: world.root))), feet = try #require(camera.screen(life.place))
        #expect(simd_distance(head, feet) > 0.3)
        #expect(abs(head.x) < 0.85 && abs(feet.x) < 0.85 && abs(head.x + feet.x) < 0.15)
    }

    @Test func handsTakeOverFromFollowing() {
        camera.follow { (Vec3(2, 0.6, 3), 1) }
        for _ in 0..<200 { camera.update(1 / 60, time: 0, isStill: false) }
        let at = camera.screen(Vec3(2, 0.85, 3))
        #expect(abs(at?.x ?? 1) < 0.05 && abs(at?.y ?? 1) < 0.2)
        // Two fingers turn around them.
        let before = camera.entity.position
        drag([CGPoint(x: 100, y: 400), CGPoint(x: 160, y: 400)], [CGPoint(x: 200, y: 400), CGPoint(x: 260, y: 400)])
        hands.changed(to: [], at: 1)
        #expect(camera.following != nil && simd_distance(camera.entity.position, before) > 1)
        #expect(abs(camera.screen(Vec3(2, 0.85, 3))?.x ?? 1) < 0.05)
        drag([CGPoint(x: 200, y: 500)], [CGPoint(x: 260, y: 500)])
        #expect(camera.following == nil)
        let held = camera.entity.position
        camera.update(1 / 60, time: 5, isStill: false)
        #expect(simd_distance(camera.entity.position, held) < 0.001, "It stays where the finger holds it")
    }
}
