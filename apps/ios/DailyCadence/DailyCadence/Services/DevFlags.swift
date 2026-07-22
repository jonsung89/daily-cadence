import Foundation

/// Launch-argument switches for simulator/dev/UI-test runs.
///
/// Every flag hard-returns its default in Release builds — TestFlight
/// and App Store binaries can't be nudged with launch arguments.
enum DevFlags {
    /// True when XCTest is loaded into THIS process — i.e. the app is
    /// hosting a unit-test run. UI tests stay false (the runner is a
    /// separate process; the app itself never loads XCTest), and
    /// production can never be true (XCTest doesn't ship in the app).
    ///
    /// Used by `AuthStore` to keep the unit-test host signed OUT so
    /// store tests can't persist to the live backend. That leak was
    /// real: every full unit-suite run since at least 2026-07-16 was
    /// inserting fixture notes ("First", "X", "Today's note", …) into
    /// the dev account through the keychain session the test host
    /// inherited.
    static var isUnitTesting: Bool {
        NSClassFromString("XCTestCase") != nil
    }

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

    /// `-devSeedHealthData` — write one week of synthetic Health
    /// samples (steps, energy, sleep, heart, workouts) into the
    /// simulator's Health store so the dashboard can be verified with
    /// data through the SAME read pipeline the device uses. Requests
    /// write authorization, which Release builds never do.
    static var seedHealthData: Bool {
        #if DEBUG
        return ProcessInfo.processInfo.arguments.contains("-devSeedHealthData")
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
