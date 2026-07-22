import XCTest

/// Dev-only visual capture: drives the workout editor into interesting
/// states and writes PNGs to the host path in `CAPTURE_DIR` (simulator
/// processes share the mac filesystem, so this lands where the dev
/// session can inspect it). Skipped entirely when the env var is absent
/// — CI and normal test runs never pay for it.
final class WorkoutScreenCaptureUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private var captureDir: String? {
        ProcessInfo.processInfo.environment["CAPTURE_DIR"]
    }

    private func snap(_ app: XCUIApplication, _ name: String) {
        guard let captureDir else { return }
        let png = app.screenshot().pngRepresentation
        let url = URL(fileURLWithPath: captureDir).appendingPathComponent("\(name).png")
        try? png.write(to: url)
    }

    @MainActor
    func testCaptureWorkoutEditorStates() throws {
        try XCTSkipIf(captureDir == nil, "CAPTURE_DIR not set — capture run only")

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestBypassOnboarding"]
        app.launch()

        let fab = app.buttons["Add a note"].firstMatch
        XCTAssertTrue(fab.waitForExistence(timeout: 10))
        fab.tap()
        snap(app, "10-fab-menu")

        app.buttons["Workout"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["New workout"].waitForExistence(timeout: 5))
        snap(app, "11-workout-editor-empty")

        app.buttons["Add exercise"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Add exercise"].waitForExistence(timeout: 5))
        // Give the catalog load a beat so the state (error row pre-
        // migration / list post-migration) settles before the frame.
        Thread.sleep(forTimeInterval: 2.0)
        snap(app, "12-exercise-picker")

        let searchField = app.textFields["Search exercises"].firstMatch
        if searchField.waitForExistence(timeout: 3) {
            searchField.tap()
            searchField.typeText("Back Squat")
            Thread.sleep(forTimeInterval: 1.0)
            snap(app, "13-picker-search-create")
        }

        app.navigationBars["Add exercise"].buttons["Cancel"].tap()

        // Leave without saving.
        let cancel = app.navigationBars["New workout"].buttons["Cancel"]
        if cancel.waitForExistence(timeout: 3) {
            cancel.tap()
            let discard = app.alerts.buttons["Discard Draft"].firstMatch
            if discard.waitForExistence(timeout: 3) { discard.tap() }
        }
    }

    @MainActor
    func testCaptureSeededHealthDashboard() throws {
        try XCTSkipIf(captureDir == nil, "CAPTURE_DIR not set — capture run only")

        let app = XCUIApplication()
        app.launchArguments = [
            "-uiTestBypassOnboarding",
            "-devInitialTab", "progress",
            "-devSeedHealthData",
        ]
        app.launch()

        // The seeder's requestAuthorization suspends on the Health
        // permission sheet; grant everything. Element names vary a bit
        // across iOS versions — try the known shapes, snap regardless.
        Thread.sleep(forTimeInterval: 3.0)
        snap(app, "50-health-permission-sheet")

        let turnOnAllText = app.staticTexts["Turn On All"].firstMatch
        let turnOnAllButton = app.buttons["Turn On All"].firstMatch
        if turnOnAllText.waitForExistence(timeout: 4) {
            turnOnAllText.tap()
        } else if turnOnAllButton.exists {
            turnOnAllButton.tap()
        }
        Thread.sleep(forTimeInterval: 0.5)
        snap(app, "51-health-permission-toggled")

        let allowNav = app.navigationBars.buttons["Allow"].firstMatch
        let allowFlat = app.buttons["Allow"].firstMatch
        if allowNav.waitForExistence(timeout: 3) {
            allowNav.tap()
        } else if allowFlat.waitForExistence(timeout: 2) {
            allowFlat.tap()
        }

        // Seeding writes + refresh; then the dashboard should show the
        // synthetic week (steps, kcal, sleep sparkline, workouts).
        Thread.sleep(forTimeInterval: 8.0)
        snap(app, "52-dashboard-seeded-today")

        let weekSegment = app.buttons["This Week"].firstMatch
        if weekSegment.waitForExistence(timeout: 3) {
            weekSegment.tap()
            Thread.sleep(forTimeInterval: 1.5)
            snap(app, "53-dashboard-seeded-week")
        }
    }

    @MainActor
    func testCaptureLiveWorkoutSurfaces() throws {
        try XCTSkipIf(captureDir == nil, "CAPTURE_DIR not set — capture run only")

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestBypassOnboarding", "-devPresentWorkoutEditor"]
        app.launch()

        XCTAssertTrue(app.navigationBars["New workout"].waitForExistence(timeout: 10))
        snap(app, "40-workout-editor-preset")

        app.buttons["Add exercise"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Add exercise"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 2.5)   // catalog + last-logged fetch
        snap(app, "41-picker-live-catalog")

        // Select the live exercise and show the sets editor with
        // last-logged placeholders.
        let row = app.buttons["UITest Squat"].firstMatch
        if row.waitForExistence(timeout: 3) {
            row.tap()
            let cta = app.buttons["Add 1 exercise"].firstMatch
            if cta.waitForExistence(timeout: 3) {
                cta.tap()
                Thread.sleep(forTimeInterval: 1.0)
                snap(app, "42-entry-card-live")
                // Progress chart via the entry menu.
                app.buttons["UITest Squat options"].firstMatch.tap()
                let progress = app.buttons["View progress"].firstMatch
                if progress.waitForExistence(timeout: 3) {
                    progress.tap()
                    Thread.sleep(forTimeInterval: 3.0)
                    snap(app, "43-progress-chart-live")
                }
            }
        }
    }

    @MainActor
    func testCaptureDashboardAndConnectHealth() throws {
        try XCTSkipIf(captureDir == nil, "CAPTURE_DIR not set — capture run only")

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestBypassOnboarding"]
        app.launch()

        let progressTab = app.buttons["Progress"].firstMatch
        XCTAssertTrue(progressTab.waitForExistence(timeout: 10))
        progressTab.tap()
        Thread.sleep(forTimeInterval: 2.0)
        snap(app, "30-dashboard-initial")

        // Connect Apple Health if the card is up (first run on this sim).
        let connect = app.buttons["connectHealthButton"].firstMatch
        if connect.waitForExistence(timeout: 3) {
            connect.tap()
            // Health permission sheet (in-process). Enable everything,
            // then Allow. Element names differ slightly across iOS
            // versions — try the common ones, screenshot regardless.
            Thread.sleep(forTimeInterval: 2.5)
            snap(app, "31-health-permission-sheet")
            let turnOnAll = app.staticTexts["Turn On All"].firstMatch
            if turnOnAll.waitForExistence(timeout: 3) {
                turnOnAll.tap()
            }
            let allow = app.navigationBars.buttons["Allow"].firstMatch
            if allow.waitForExistence(timeout: 3) {
                allow.tap()
            } else {
                let allowFlat = app.buttons["Allow"].firstMatch
                if allowFlat.waitForExistence(timeout: 2) { allowFlat.tap() }
            }
            Thread.sleep(forTimeInterval: 3.0)
            snap(app, "32-dashboard-connected")
        }

        // Week scope.
        let weekSegment = app.buttons["This Week"].firstMatch
        if weekSegment.waitForExistence(timeout: 3) {
            weekSegment.tap()
            Thread.sleep(forTimeInterval: 1.0)
            snap(app, "33-dashboard-week")
        }
    }

    @MainActor
    func testCaptureCalendarTab() throws {
        try XCTSkipIf(captureDir == nil, "CAPTURE_DIR not set — capture run only")

        let app = XCUIApplication()
        app.launchArguments = ["-uiTestBypassOnboarding"]
        app.launch()

        let calendarTab = app.buttons["Calendar"].firstMatch
        XCTAssertTrue(calendarTab.waitForExistence(timeout: 10), "Calendar tab should exist")
        calendarTab.tap()
        Thread.sleep(forTimeInterval: 2.5)   // let the month summary land
        snap(app, "20-calendar-current-month")

        // Page back one month via the chevron, capture, then return.
        app.buttons["Previous month"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 1.5)
        snap(app, "21-calendar-previous-month")

        let todayPill = app.buttons["Today"].firstMatch
        XCTAssertTrue(todayPill.waitForExistence(timeout: 3), "Today pill should appear off-month")
        todayPill.tap()
        Thread.sleep(forTimeInterval: 1.0)

        // Tap today's cell → should land on the Today tab.
        let dayLabel = Calendar.current.component(.day, from: .now)
        let cell = app.buttons.matching(
            NSPredicate(format: "label BEGINSWITH %@ AND label CONTAINS %@",
                        Date.now.formatted(.dateTime.weekday(.wide)), "\(dayLabel)")
        ).firstMatch
        if cell.exists {
            cell.tap()
            Thread.sleep(forTimeInterval: 1.5)
            snap(app, "22-calendar-tap-day-lands-today")
        }
    }
}
