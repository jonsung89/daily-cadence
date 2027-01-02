import SwiftUI

/// The pages of a challenge, pushed on the Goals tab.
enum ChallengeRoute: Hashable {
    case list
    case past
    /// A ready-made challenge, by its id.
    case join(String)
    /// Before it starts, or to change one that's going.
    case setup(Challenge, isNew: Bool)
    case day(UUID)
    case days(UUID)
    case photos(UUID)
    case board(UUID)
    case settings(UUID)
    case end(UUID)
}

/// Goes to a page from a button. `NavigationLink(value: ChallengeRoute)` works too.
struct ChallengeNavigator {
    /// Adds a page.
    var open: (ChallengeRoute) -> Void = { _ in }
    /// Leaves everything above the Goals tab and shows only this page. `nil` is the tab itself.
    var replaceAll: (ChallengeRoute?) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var challengeNavigator = ChallengeNavigator()
}

struct ChallengeDestination: View {
    let route: ChallengeRoute

    var body: some View {
        switch route {
        case .list: ChallengeListScreen()
        case .past: PastChallengesScreen()
        case .join(let preset): ChallengeJoinScreen(presetId: preset)
        case .setup(let challenge, let isNew): ChallengeSetupScreen(challenge: challenge, isNew: isNew)
        case .day(let id): ChallengeDayScreen(challengeId: id)
        case .days(let id): ChallengeDaysScreen(challengeId: id)
        case .photos(let id): ChallengePhotosScreen(challengeId: id)
        case .board(let id): VisionBoardScreen(challengeId: id)
        case .settings(let id): ChallengeSettingsScreen(challengeId: id)
        case .end(let id): ChallengeEndScreen(challengeId: id)
        }
    }
}
