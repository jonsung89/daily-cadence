#if DEBUG
import SwiftUI

/// A private stage for checking the poses with -devChallenge island.
struct IslandChallengeExample: View {
    @State private var stage = IslandStage()

    private struct Example: IslandChallengeSource {
        let challenges: [Challenge]
        let days: [ChallengeDay]
        let hasLoaded = true, loadFailed = false

        init() {
            let preset = ChallengePreset.all[0]
            let challenge = preset.challenge(preset.levels[0], startsOn: CalendarDay.today.adding(-7))
            challenges = [challenge]
            days = (1...8).map { number in
                var day = ChallengeDay(challengeId: challenge.id, day: challenge.day(numbered: number))
                for (i, task) in challenge.tasks.enumerated() {
                    day.entries[task.id] = .init(isDone: true, byHand: true, changedAt: .now.addingTimeInterval(-Double(i)))
                }
                return day
            }
        }

        func allDays(_ id: UUID) -> [ChallengeDay] { days }
        func day(_ id: UUID, on day: CalendarDay) -> ChallengeDay {
            days.first { $0.day == day } ?? ChallengeDay(challengeId: id, day: day)
        }
        func loadLatest() async -> Bool { true }
        func today(for challenge: Challenge) -> CalendarDay { days.last!.day }
    }

    var body: some View {
        IslandView(stage: stage)
            .ignoresSafeArea()
            .accessibilityElement()
            .accessibilityLabel("Lantern island, 48 tasks done")
            .task {
                let source = Example(), start = source.days[0].day.monthStart
                var island = Island(year: start.year, start: start, name: "Lantern", seed: 7)
                let growth = Island.ChallengeGrowth(source, island: island)
                island.update(counts: [:], goals: [], challenges: growth)
                var scene = island.scene
                scene.activities = source.activities
                let args = ProcessInfo.processInfo.arguments
                func value(_ key: String) -> String? {
                    guard let i = args.firstIndex(of: key), args.indices.contains(i + 1) else { return nil }
                    return args[i + 1]
                }
                let act = value("-islandAct").flatMap(IslandRoutine.init(rawValue:))
                scene.sky.weather = value("-islandWeather").flatMap(IslandSky.Weather.init(rawValue:)) ?? .sunny
                scene.sky.hour = value("-islandHour").flatMap(Float.init) ?? (act == .sleep ? 21 : 14)
                let world = stage.world
                world.life?.isFree = false
                world.life?.repeating = act
                world.camera.look(.home, animated: false)
                await world.show(scene, animated: false)
                world.life?.isFree = true
                if let act, !world.isStill { world.life?.play(act) }
                if args.contains("-islandZoom"), let life = world.life {
                    world.camera.follow { [weak life] in (life?.middle ?? .zero, 1) }
                }
            }
    }
}
#endif
