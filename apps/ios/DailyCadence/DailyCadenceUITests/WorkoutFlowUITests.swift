import XCTest

/// End-to-end UI coverage for the workout logging flow (Beyond-MVP
/// block). Runs against the live dev Supabase project using the
/// simulator Keychain's dev session + `-uiTestBypassOnboarding`.
///
/// Two tiers:
/// - `testWorkoutEditorRendersFromFAB` — pure client: FAB → Workout →
///   editor shell (seeded title, Exercises section, picker sheet). Runs
///   green even before the exercise-tracking migration is applied (the
///   picker degrades to its error row, which the test tolerates).
/// - `testCreateExerciseLogSetsAndSave` — full round-trip: create a
///   catalog exercise, log a set, save, verify the card summary on the
///   timeline. Requires migration 20260722000001 on the server.
final class WorkoutFlowUITests: XCTestCase {

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launchApp() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestBypassOnboarding"]
        app.launch()
        return app
    }

    /// FAB menu → Workout → editor renders with the preset applied.
    @MainActor
    func testWorkoutEditorRendersFromFAB() throws {
        let app = launchApp()

        // FAB is a Menu labeled "Add a note"; first tap expands it.
        let fab = app.buttons["Add a note"].firstMatch
        XCTAssertTrue(fab.waitForExistence(timeout: 10), "FAB should be on the Today screen")
        fab.tap()

        let workoutItem = app.buttons["Workout"].firstMatch
        XCTAssertTrue(workoutItem.waitForExistence(timeout: 5), "FAB menu should list Workout")
        Thread.sleep(forTimeInterval: 0.5)
        workoutItem.tap()

        // Editor: nav title "New workout", seeded time-of-day title,
        // Exercises section with the add button.
        //
        // This is the first use of the menu after launch on purpose: that
        // is when the editor used to open as a plain note, because the
        // sheet was built before it could see the preset.
        XCTAssertTrue(
            app.navigationBars["New workout"].waitForExistence(timeout: 5),
            "The first Workout after launch should open the workout editor"
        )
        let addExercise = app.buttons["Add exercise"].firstMatch
        XCTAssertTrue(addExercise.waitForExistence(timeout: 5), "Exercises section should render for workout type")

        // Picker sheet presents. Pre-migration it shows the load-error
        // row; post-migration the search field. Either proves the sheet
        // mounted and didn't crash.
        addExercise.tap()
        let pickerTitle = app.navigationBars["Add exercise"].firstMatch
        XCTAssertTrue(pickerTitle.waitForExistence(timeout: 5), "Exercise picker should present")

        let searchField = app.searchFields["Search exercises"].firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5), "Picker search field should render")

        // Close picker + editor without saving (Cancel path) so the run
        // leaves no residue on the timeline.
        app.navigationBars["Add exercise"].buttons["Cancel"].tap()
        let editorCancel = app.navigationBars["New workout"].buttons["Cancel"]
        XCTAssertTrue(editorCancel.waitForExistence(timeout: 3))
        editorCancel.tap()
        // Seeded title counts as content → confirm-discard alert.
        let discard = app.alerts.buttons["Discard Draft"].firstMatch
        if discard.waitForExistence(timeout: 3) {
            discard.tap()
        }
        XCTAssertTrue(fab.waitForExistence(timeout: 5), "Should land back on Today")
    }

    /// Full round-trip: catalog create → set entry → save → card
    /// summary. Requires the server migration; fails at the create step
    /// if `exercises` doesn't exist yet.
    @MainActor
    func testCreateExerciseLogSetsAndSave() throws {
        // Enter the workout editor via the dev flag. The menu path is
        // covered by testWorkoutEditorRendersFromFAB.
        let app = XCUIApplication()
        app.launchArguments = ["-uiTestBypassOnboarding", "-devPresentWorkoutEditor"]
        app.launch()

        XCTAssertTrue(
            app.navigationBars["New workout"].waitForExistence(timeout: 10),
            "Workout preset editor should auto-present"
        )

        let addExercise = app.buttons["Add exercise"].firstMatch
        XCTAssertTrue(addExercise.waitForExistence(timeout: 5))
        addExercise.tap()

        // Search for a (probably missing) exercise, create it inline.
        let searchField = app.searchFields["Search exercises"].firstMatch
        XCTAssertTrue(searchField.waitForExistence(timeout: 5))
        searchField.tap()
        let name = "UITest Squat"
        searchField.typeText(name)

        let createRow = app.buttons["Create \u{201C}\(name)\u{201D}"].firstMatch
        if createRow.waitForExistence(timeout: 5) {
            createRow.tap()
            // Tag it Legs, then create.
            let legsChip = app.buttons["Legs"].firstMatch
            if legsChip.waitForExistence(timeout: 3) { legsChip.tap() }
            let createButton = app.buttons["Create & select"].firstMatch
            XCTAssertTrue(createButton.waitForExistence(timeout: 3))
            createButton.tap()
        } else {
            // Already exists from a prior run — select it from the list.
            let row = app.buttons[name].firstMatch
            XCTAssertTrue(row.waitForExistence(timeout: 5), "Exercise row should exist")
            row.tap()
        }

        // Bottom CTA appears once one exercise is selected.
        let addCTA = app.buttons["Add 1 exercise"].firstMatch
        XCTAssertTrue(addCTA.waitForExistence(timeout: 10), "Create should select the new exercise")
        addCTA.tap()

        // Entry card renders with one starter set; type weight + reps.
        let weightField = app.textFields.matching(identifier: "workout.weightField").firstMatch
        XCTAssertTrue(weightField.waitForExistence(timeout: 5), "Set row weight field should render")
        weightField.tap()
        weightField.typeText("225")

        let repsField = app.textFields.matching(identifier: "workout.repsField").firstMatch
        XCTAssertTrue(repsField.waitForExistence(timeout: 3))
        repsField.tap()
        repsField.typeText("5")

        // Save. Title was pre-seeded by the preset so Save is enabled.
        app.navigationBars["New workout"].buttons["Save"].tap()

        // Timeline should show the workout summary from the card: the
        // exercise row with its top set, and the aggregate line whose
        // trailing figure is VOLUME (225 lb × 5 reps = 1,125 lb).
        let exerciseRow = app.staticTexts["UITest Squat"].firstMatch
        XCTAssertTrue(exerciseRow.waitForExistence(timeout: 10), "Card should list the exercise")
        let topSet = app.staticTexts["225 lb × 5"].firstMatch
        XCTAssertTrue(topSet.waitForExistence(timeout: 3), "Card should show the top set")
        let summaryRow = app.staticTexts["1 exercise · 1 set"].firstMatch
        XCTAssertTrue(summaryRow.waitForExistence(timeout: 3), "Card should render the aggregate line")
    }
}
