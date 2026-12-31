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
    /// editor on the Today screen's first appearance, so UI tests of the
    /// editor itself don't have to go through the menu first.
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

    /// `-devInitialTab <today|calendar|goals|progress|library|settings>` —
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

    /// `-devIsland <weather>,<season>,<hour>` — a set sky over the island, for
    /// screenshots and for checking weather without waiting for it.
    static var islandSky: IslandSky? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-devIsland"), args.indices.contains(index + 1) else { return nil }
        let parts = args[index + 1].split(separator: ",").map(String.init)
        guard parts.count == 3, let weather = IslandSky.Weather(rawValue: parts[0]), let season = IslandSky.Season(rawValue: parts[1]), let hour = Float(parts[2]) else { return nil }
        var sky = IslandSky()
        (sky.weather, sky.season, sky.hour) = (weather, season, hour)
        return sky
        #else
        return nil
        #endif
    }

    /// `-devPlanWriter` — made-up answers and steps in place of Apple's
    /// on-device model, which most simulators don't have.
    static var planWriter: PlanWriter? {
        #if DEBUG
        guard ProcessInfo.processInfo.arguments.contains("-devPlanWriter") else { return nil }
        var writer = PlanWriter()
        writer.isReady = { true }
        writer.askOptions = { _ in
            try await Task.sleep(for: .seconds(1.2))
            return .init(levels: ["Never tried", "I can sew a button", "A few simple things", "I make my own clothes"],
                         obstacles: ["No machine yet", "No time", "I lose patience", "Patterns confuse me", "Unlock your potential!"],
                         reasons: ["Fix my own clothes", "Make gifts", "Something just for me", "Wear things that fit"])
        }
        writer.askSteps = { _ in
            try await Task.sleep(for: .seconds(1.2))
            return .init(stages: ["Straight lines on scrap fabric", "One simple project, like a tote bag", "Something you can wear"],
                         firstWeek: "Start with 15 minutes and a few straight lines.", badDay: "Tired? Sewing on one button counts",
                         milestone: "Finish a tote bag", tip: "Pick patterns marked for beginners")
        }
        return writer
        #else
        return nil
        #endif
    }

    /// `-devYearIsOver` — the island's year has ended, to see the review.
    static var yearIsOver: Bool {
        #if DEBUG
        ProcessInfo.processInfo.arguments.contains("-devYearIsOver")
        #else
        false
        #endif
    }

    /// `-devToday 2027-01-30` — opens the app as if it's that day, for lines
    /// and pages that only show at some times of the year. New notes still
    /// get the real time.
    static var today: Date? {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-devToday"), args.indices.contains(index + 1) else { return nil }
        return CalendarDay(args[index + 1])?.date()
        #else
        return nil
        #endif
    }

    /// `-devBookHost http://127.0.0.1:54988` — looks books up on a practice
    /// server instead of Open Library.
    static let bookHost: URL? = {
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        guard let index = args.firstIndex(of: "-devBookHost"), args.indices.contains(index + 1) else { return nil }
        return URL(string: args[index + 1])
        #else
        return nil
        #endif
    }()
}
