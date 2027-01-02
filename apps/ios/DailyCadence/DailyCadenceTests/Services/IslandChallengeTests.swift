import Foundation
import simd
import Testing
@testable import DailyCadence

@MainActor
final class IslandTestChallenges: IslandChallengeSource {
    var hasLoaded = true, loadFailed = false
    var today = CalendarDay.today
    var challenges: [Challenge] = []
    var days: [ChallengeDay] = []

    func today(for challenge: Challenge) -> CalendarDay { today }
    func loadLatest() async -> Bool { hasLoaded && !loadFailed }
    func allDays(_ id: UUID) -> [ChallengeDay] { days.filter { $0.challengeId == id } }
    func day(_ id: UUID, on day: CalendarDay) -> ChallengeDay {
        days.first { $0.challengeId == id && $0.day == day } ?? ChallengeDay(challengeId: id, day: day)
    }

    func finish(_ challenge: Challenge, on date: CalendarDay) {
        var day = ChallengeDay(challengeId: challenge.id, day: date)
        for task in challenge.tasks { day.entries[task.id] = .init(isDone: true, byHand: true, changedAt: .now) }
        days.append(day)
    }
}

@MainActor
struct IslandChallengeTests {
    private let source = IslandTestChallenges()
    private let server = FakeIslandServer()
    private let user = UUID()
    private let start = CalendarDay("2027-01-01")!

    private func hard(_ on: CalendarDay) -> Challenge {
        let preset = ChallengePreset.all[0]
        return preset.challenge(preset.levels[0], startsOn: on)
    }

    private func island() -> Island { Island(year: start.year, start: start, name: "Clover", seed: 7) }

    private func loaded() async -> IslandStore {
        let goals = GoalStore(root: nil, server: NoGoalServer())
        let source = self.source
        let store = IslandStore(root: nil, server: server, goals: { goals }, challenges: { source })
        await goals.load(userId: user)
        await store.load(userId: user)
        return store
    }

    @Test(arguments: ["PGRST205", "42P01"])
    func missingTablesAllowAnEmptyIslandButNeverIgnoreLocalChallenges(_ code: String) async {
        let remote = ChallengeTestServer(), files = ChallengeFiles(root: nil)
        remote.tableError = code
        let challenges = ChallengeStore(server: remote, files: files)
        let goals = GoalStore(root: nil, server: NoGoalServer())
        let islands = IslandStore(root: nil, server: server, goals: { goals }, challenges: { challenges })
        await goals.load(userId: user)
        await challenges.load(userId: user)
        await islands.load(userId: user)
        #expect(islands.shown != nil && !islands.isWaiting)
        server.stored[start.year] = island()
        await islands.load(userId: user)
        let next = CalendarDay("2028-01-01")!
        remote.offline = true
        #expect(await !islands.moveOn(with: [], today: next))
        remote.offline = false
        #expect(await islands.moveOn(with: [], today: next))
        #expect(islands.current?.year == next.year)
        challenges.save(hard(next))
        await challenges.retry()
        challenges.resetForUserChange()
        let reopened = ChallengeStore(server: remote, files: files)
        await reopened.load(userId: user)
        #expect(reopened.loadFailed && reopened.challenges.count == 1)
        #expect(await !reopened.loadLatest())
    }

    @Test func firstChallengeGrowsOncePerCheckAndChangesTheBuildPace() async throws {
        let challenge = hard(.today)
        source.challenges = [challenge]
        source.hasLoaded = false
        let store = await loaded()
        #expect(store.isWaiting && store.current == nil)
        source.hasLoaded = true
        store.refresh()
        #expect(!store.isWaiting && store.current?.plots.first?.goalId == challenge.id)
        #expect(store.perWeek == 42)
        store.pick(.bench, tint: "")
        source.finish(challenge, on: .today)
        store.refresh()
        let grown = try #require(store.current)
        #expect(grown.tasks == 6 && grown.thirsty == [0])
        #expect(grown.progress == 6 && grown.build != nil)
        #expect(grown.props.mat && grown.props.water && grown.props.bench && grown.props.books == 1)
        #expect(store.activities.contains(.pushups) && store.activities.contains(.read))
        store.markSeen(6)
        source.days[0].entries[challenge.tasks[0].id]?.isDone = false
        store.refresh()
        #expect(store.current?.tasks == 5 && store.current?.seen == 5)
        #expect(store.current?.props == grown.props && !store.activities.contains(.lift))
        source.today = CalendarDay.today.adding(1)
        #expect(store.activities.isEmpty)
    }

    @Test func aSlowOrFailedAnswerDoesNotUndoChecks() async throws {
        let challenge = hard(start)
        source.challenges = [challenge]
        source.finish(challenge, on: start)
        var existing = island()
        existing.update(counts: [:], goals: [], challenges: .init(source, island: existing))
        server.stored[start.year] = existing
        source.days = []
        source.hasLoaded = false
        let store = await loaded()
        #expect(store.current == existing)
        source.loadFailed = true
        source.hasLoaded = true
        store.refresh()
        store.rename("Peach")
        await store.send()
        #expect(store.current?.order == existing.order && store.current?.props == existing.props)
        #expect(await !store.moveOn(with: [], today: start.adding(365)))
        source.loadFailed = false
        source.finish(challenge, on: start)
        source.days[0].entries[challenge.tasks[0].id]?.isDone = false
        store.refresh()
        #expect(store.current?.tasks == 5)
    }

    private func mixedIsland() async -> (Goal, Challenge, GoalStore, Island) {
        let yesterday = CalendarDay.today.adding(-1)
        let run = Goal(name: "Run"), challenge = hard(yesterday)
        let goalServer = NoGoalServer()
        goalServer.goals = [run]
        let goals = GoalStore(root: nil, server: goalServer)
        await goals.load(userId: user)
        goals.checkOff(run.id, on: yesterday)
        source.challenges = [challenge]
        source.finish(challenge, on: yesterday)
        var saved = Island(year: CalendarDay.today.year, start: yesterday.monthStart, name: "Clover", seed: 7)
        saved.update(counts: [run.id: 1], goals: [run], challenges: .init(source, island: saved))
        server.stored[saved.year] = saved
        return (run, challenge, goals, saved)
    }

    @Test func goalsGrowWhileChallengeDaysAreMissing() async throws {
        let (run, challenge, goals, saved) = await mixedIsland()
        let source = self.source
        source.hasLoaded = false
        source.days = []
        let store = IslandStore(root: nil, server: server, goals: { goals }, challenges: { source })
        await store.load(userId: user)
        #expect(store.current == saved)

        source.loadFailed = true
        goals.checkOff(run.id, on: .today)
        store.refresh()
        await store.send()
        let offline = try #require(store.current)
        #expect(offline.order == saved.order + [0])
        #expect(offline.plots[1] == saved.plots[1] && offline.challengeMonths == saved.challengeMonths)
        #expect(offline.props == saved.props && server.stored[saved.year] == offline)
        #expect(IslandGarden.layout(offline.scene).flowers.count == saved.tasks + 1)

        source.finish(challenge, on: challenge.startsOn)
        source.finish(challenge, on: .today)
        source.hasLoaded = true
        source.loadFailed = false
        store.refresh()
        await store.send()
        let recovered = try #require(store.current)
        #expect(recovered.order.starts(with: offline.order) && recovered.plots.map(\.tasks) == [2, 12])
        #expect(recovered.props == saved.props && server.stored[saved.year] == recovered)
    }

    @Test func twoPhonesKeepTheGoalDayAndTheChallengeCheckInEitherOrder() async throws {
        let (run, challenge, goals, saved) = await mixedIsland()
        let unavailable = IslandTestChallenges()
        unavailable.loadFailed = true
        let phone = IslandStore(root: nil, server: server, goals: { goals }, challenges: { unavailable })
        await phone.load(userId: user)
        goals.checkOff(run.id, on: .today)
        phone.refresh()
        let offline = try #require(phone.current)

        source.finish(challenge, on: .today)
        for task in challenge.tasks.dropFirst() { source.days[1].entries[task.id] = nil }
        var online = saved
        online.update(counts: [run.id: 1], goals: [run], challenges: .init(source, island: saved))
        for joined in [offline.joined(with: online), online.joined(with: offline)] {
            #expect(joined.plots.map(\.tasks) == [2, 7] && joined.order.starts(with: saved.order))
            #expect(joined.challengeMonths == online.challengeMonths && joined.props == online.props)
            #expect(joined.order.count == 9 && joined.order.count { $0 == 0 } == 2)
        }
        server.stored[saved.year] = online
        await phone.send()
        #expect(server.stored[saved.year]?.plots.map(\.tasks) == [2, 7])
    }

    @Test func earlierTriesAndRemovedTasksStayOnTheRightYear() async throws {
        let january = CalendarDay("2028-01-01")!
        var challenge = hard(january)
        challenge.earlierTries = [.init(start: january.adding(-2), end: january.adding(-1))]
        source.finish(challenge, on: start.adding(-1))
        source.finish(challenge, on: january.adding(-2))
        challenge.tasks.removeLast()
        // Only the new year earns the mat.
        source.days[1].entries[challenge.tasks[0].id]?.isDone = false
        source.challenges = [challenge]
        source.finish(challenge, on: january)
        server.stored[start.year] = island()
        let store = await loaded()
        #expect(store.current?.tasks == 10)
        store.sail(today: january)
        let old = try #require(store.islands.first)
        let review = old.review(monthly: [:], goals: [])
        #expect(old.isFinished && old.tasks == 5 && review.months[11] == 5 && review.total == 5)
        #expect(!old.props.mat && store.current?.props.mat == true)
        #expect(store.current?.tasks == 5 && store.current?.plots.first?.goalId == challenge.id)
        source.challenges[0].leftAt = .now
        store.refresh()
        #expect(store.current?.tasks == 5 && store.activities.isEmpty && store.perWeek == 1)
    }

    @Test func fullGardenKeepsEveryFlowerAndFitsTheSavedRow() throws {
        var challenge = hard(start), year = island()
        source.challenges = [challenge]
        for n in 0..<75 { source.finish(challenge, on: start.adding(n)) }
        year.update(counts: [:], goals: [], challenges: .init(source, island: year))
        let garden = IslandGarden.layout(year.scene)
        #expect(year.tasks == 450 && year.props.books == 8)
        #expect(garden.flowers.count == 450 && Set(garden.flowers).count == 450)
        #expect(year.treeCount == garden.trees.count + 1)
        challenge.length = 365
        challenge.tasks += challenge.tasks.map { task in var copy = task; copy.id = UUID(); return copy }
        source.challenges = [challenge]
        source.days = []
        for n in 0..<365 { source.finish(challenge, on: start.adding(n)) }
        year.update(counts: [:], goals: [], challenges: .init(source, island: year))
        let full = IslandGarden.layout(year.scene)
        #expect(year.tasks == 4380 && full.flowers.count == 4380 && Set(full.flowers).count == 4380)
        #expect(full.flowers.allSatisfy { !$0.isBud || $0.tall + $0.size < 0.2 })
        let data = try JSONEncoder().encode(year)
        // PostgreSQL adds spaces after commas and colons in jsonb::text.
        #expect(data.count + data.count { $0 == 44 || $0 == 58 } < 200_000)
        #expect(try JSONDecoder().decode(Island.self, from: data) == year)
    }

    @Test func olderIslandKeepsItsGardenAndBothPhonesKeepTheirBuilds() throws {
        let goal = Goal(name: "Run")
        var before = island()
        before.update(counts: [goal.id: 120], goals: [goal])
        before.built = [.init(item: .fire, tint: "")]
        let data = try JSONEncoder().encode(before)
        var old = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
        old["props"] = nil
        old["challengeMonths"] = nil
        var a = try JSONDecoder().decode(Island.self, from: JSONSerialization.data(withJSONObject: old))
        #expect(a == before)
        let challenge = hard(start)
        source.challenges = [challenge]
        for n in 0..<11 { source.finish(challenge, on: start.adding(n)) }
        a.update(counts: [goal.id: 120], goals: [goal], challenges: .init(source, island: a))
        let original = IslandGarden.layout(before.scene), now = IslandGarden.layout(a.scene)
        #expect(now.flowers.starts(with: original.flowers) && now.trees.starts(with: original.trees))
        #expect(a.plots.first == before.plots.first && a.props.books == 2)
        var b = before
        b.built = [.init(item: .bench, tint: "")]
        b.props.books = 5
        for result in [a.joined(with: b), b.joined(with: a)] {
            #expect(result.builtItems == [.fire, .bench] && result.props.mat && result.props.books == 5)
            #expect(result.order == a.order && result.challengeMonths == a.challengeMonths)
        }
    }

    @Test func aPhoneWithOnlyChallengeDaysKeepsTheExistingGoalBeds() {
        let run = Goal(name: "Run"), challenge = hard(start)
        var old = island(), phone = island()
        old.update(counts: [run.id: 2], goals: [run])
        source.challenges = [challenge]
        source.finish(challenge, on: start)
        phone.update(counts: [:], goals: [], challenges: .init(source, island: phone))
        for merged in [phone.joined(with: old), old.joined(with: phone)] {
            #expect(merged.plots.map(\.goalId) == [run.id, challenge.id])
            #expect(merged.order == [0, 0, 1, 1, 1, 1, 1, 1])
            #expect(IslandGarden.layout(merged.scene).flowers.starts(with: IslandGarden.layout(old.scene).flowers))
        }
    }

    @Test func aCheckStartsAnActivityAndNightEndsTheWorkout() async throws {
        let world = IslandWorld(), life = try #require(world.life)
        var scene = IslandScene()
        scene.plots = [.init(tasks: 1, flower: "#f4a6bd", fruit: "#8f2848", isChallenge: true)]
        scene.props.mat = true
        scene.order = [0]
        scene.activities = [.pushups]
        await world.show(scene, animated: false)
        for _ in 0..<240 {
            world.update(1 / 30)
            if life.act == .pushups && life.spent > 1.5 { break }
        }
        #expect(life.act == .pushups && !life.isWalking)
        #expect(world.keepsakes.mat?.contains(life.at, margin: 0.01) == true)
        scene.sky.hour = 23
        await world.setSky(scene.sky)
        #expect(life.act != .pushups)
        scene.sky.hour = 12
        scene.sky.weather = .rain
        #expect(!IslandRoutine.pushups.suits(scene.sky))
    }

    @Test func keepsakesStayClearAtEveryStage() {
        var year = island()
        let challenge = hard(start)
        source.challenges = [challenge]
        for n in 0..<75 { source.finish(challenge, on: start.adding(n)) }
        year.update(counts: [:], goals: [], challenges: .init(source, island: year))
        func check(_ scene: IslandScene) {
            let garden = IslandGarden.layout(scene), places = garden.keepsakes.places
            #expect(places.count == 4)
            if let mat = garden.keepsakes.mat, !mat.onPier {
                let front = mat.at.y + mat.half.y
                #expect(!garden.flowers.contains { abs($0.x - mat.at.x) <= mat.half.x && (front...front + 0.75).contains($0.z) })
            }
            for (i, place) in places.enumerated() {
                #expect(!garden.flowers.contains { place.contains([$0.x, $0.z], margin: 0.18) })
                #expect(!IslandLand.path.contains { place.contains($0, margin: 0.27) })
                #expect(!place.contains(IslandCats.nook, margin: 0.42))
                #expect(!(IslandGarden.plots + IslandGarden.grove).contains { place.contains($0, margin: 0.2) })
                for other in places.prefix(i) {
                    let space = simd_abs(place.at - other.at) - place.half - other.half
                    #expect(space.x > 0 || space.y > 0)
                }
                for item in IslandItem.allCases where scene.shows(item) {
                    let spot = item.spot(hasLand: scene.shows(.land))
                    #expect(!place.contains([spot.x, spot.z], margin: max(0.18, item.info.room)))
                }
            }
        }
        check(year.scene)
        for stage in IslandItem.stages {
            for item in stage.items {
                year.built.append(.init(item: item, tint: ""))
                check(year.scene)
            }
        }
    }
}
