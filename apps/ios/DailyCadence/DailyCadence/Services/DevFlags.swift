import Foundation

/// Launch-argument switches for simulator/dev/UI-test runs.
///
/// Every flag hard-returns its default in Release builds — TestFlight
/// and App Store binaries can't be nudged with launch arguments.
enum DevFlags {
    /// `-uiTestBypassOnboarding` — skip the onboarding-flow gate in
    /// `RootView` so automated runs land straight on the app shell.
    /// (The Keychain session must already exist; pair with the sign-in
    /// screen's dev button on a fresh simulator.)
    static var bypassOnboarding: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-uiTestBypassOnboarding")
        #else
        return false
        #endif
    }

    /// `-devPresentWorkoutEditor` — auto-present the FAB → Workout
    /// editor on the Today screen's first appearance. Exists because
    /// SwiftUI Menu popups report accessibility frames offset from
    /// their visual rows on some simulator configs, making XCUITest
    /// menu-item taps land on the wrong action; the E2E workout test
    /// enters the editor through this flag instead. Human taps on the
    /// real menu are unaffected (they aim at what they see).
    static var presentWorkoutEditor: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-devPresentWorkoutEditor")
        #else
        return false
        #endif
    }

    /// `-devInitialTab <today|calendar|progress|library|settings>` —
    /// open the app on a specific tab. Lets headless simulator runs
    /// (simctl launch + screenshot) inspect any tab without UI-test
    /// tap choreography.
    static var initialTab: String? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-devInitialTab"),
              args.indices.contains(index + 1)
        else { return nil }
        return args[index + 1]
        #else
        return nil
        #endif
    }
}
