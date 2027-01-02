#if DEBUG
import SwiftUI

/// `-devChallenge <page>` opens one page of a made-up challenge, without an
/// account: list, past, join, setup, day, days, photos, board, settings, end,
/// section, or editor. Nothing is saved.
struct ChallengeExample: View {
    static var page: String? {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-devChallenge"), args.indices.contains(index + 1) else { return nil }
        return args[index + 1]
    }
    /// `-devChallengeDay 13` is which day it is. 76 is after the end.
    static var number: Int {
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-devChallengeDay"), args.indices.contains(index + 1) else { return 13 }
        return Int(args[index + 1]) ?? 13
    }

    let page: String
    private let challenge = Self.example
    @State private var path: [ChallengeRoute] = []

    /// Made once. Filling the store on every `init` would redraw `RootView` forever.
    private static let example: Challenge = {
        let preset = ChallengePreset.all[0]
        let challenge = preset.challenge(preset.levels[0], startsOn: CalendarDay.today.adding(1 - number))
        var days: [ChallengeDay] = []
        for n in 1...min(number, challenge.length) {
            var day = ChallengeDay(challengeId: challenge.id, day: challenge.day(numbered: n))
            for (i, task) in challenge.tasks.enumerated() where n < number || [0, 3, 4].contains(i) {
                day.entries[task.id] = .init(isDone: true, byHand: true, changedAt: .now)
            }
            day.mark = [3: .star, 6: .smile, 7: .heart, 10: .star][n] ?? .check
            days.append(day)
        }
        ChallengeStore.shared.showExample(challenge, days: days)
        return challenge
    }()

    init(page: String) { self.page = page }

    var body: some View {
        NavigationStack(path: $path) {
            start.navigationDestination(for: ChallengeRoute.self) { ChallengeDestination(route: $0) }
        }
        .environment(\.challengeNavigator, .init(open: { path.append($0) }, replaceAll: { path = $0.map { [$0] } ?? [] }))
    }

    @ViewBuilder private var start: some View {
        switch page {
        case "list": ChallengeDestination(route: .list)
        case "past": ChallengeDestination(route: .past)
        case "join": ChallengeDestination(route: .join("75"))
        case "setup": ChallengeDestination(route: .setup(challenge, isNew: true))
        case "days": ChallengeDestination(route: .days(challenge.id))
        case "photos": ChallengeDestination(route: .photos(challenge.id))
        case "board": ChallengeDestination(route: .board(challenge.id))
        case "settings": ChallengeDestination(route: .settings(challenge.id))
        case "end": ChallengeDestination(route: .end(challenge.id))
        case "section": ScrollView { ChallengesSection().padding() }
        case "editor": VisionBoardEditor(challengeId: challenge.id, facts: challenge.boardFacts)
        case "island": IslandChallengeExample()
        default: ChallengeDestination(route: .day(challenge.id))
        }
    }
}
#endif
