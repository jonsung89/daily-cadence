import XCTest

/// Goals from the first tap to the island. Like the workout flow, these need
/// a signed-in simulator and make real goals in that account, so run them
/// against a test server. Set `TEST_RUNNER_SHOTS` to a folder to keep a
/// picture of every step.
final class GoalFlowUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() {
        continueAfterFailure = false
    }

    @MainActor
    private func launch(tab: String, _ more: [String] = []) {
        app = XCUIApplication()
        app.launchArguments = ["-uiTestBypassOnboarding", "-devInitialTab", tab, "-devIsland", ProcessInfo.processInfo.environment["SKY"] ?? "sunny,spring,13"] + more
        app.launch()
    }

    @MainActor
    private func shot(_ name: String, after seconds: Double = 0.8) {
        Thread.sleep(forTimeInterval: seconds)
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(filePath: folder).appending(path: "\(name).png"))
    }

    @MainActor
    private func tap(_ label: String, in elements: XCUIElementQuery? = nil, file: StaticString = #filePath, line: UInt = #line) {
        let button = (elements ?? app.buttons)[label].firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 6), "\(label) should be there", file: file, line: line)
        button.tap()
    }

    @MainActor
    func testMakesAPersonAndPicksABuild() {
        launch(tab: "goals")
        let card = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' island'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        shot("island-1-card", after: 4)
        card.tap()
        shot("island-2-welcome", after: 2)
        tap("Make your little person")
        XCTAssertTrue(app.navigationBars["Who lives here?"].waitForExistence(timeout: 5))
        shot("island-3-look", after: 1.5)
        tap("Hair")
        tap("Curls")
        shot("island-4-hair", after: 1.5)
        tap("Extras")
        tap("Straw hat")
        tap("Backpack")
        shot("island-5-extras", after: 1.5)
        tap("Done")
        XCTAssertTrue(app.navigationBars["What should we build?"].waitForExistence(timeout: 5))
        shot("island-6-builds", after: 3)
        tap("Campfire")
        shot("island-7-picked", after: 1.5)
        tap("Start building")
        XCTAssertTrue(app.staticTexts["Campfire, 0 of 5"].waitForExistence(timeout: 5) || app.buttons.matching(NSPredicate(format: "label CONTAINS 'Campfire, 0 of 5'")).firstMatch.exists)
        shot("island-8-building", after: 1.5)
        tap("More")
        shot("island-9-menu")
        tap("See the whole island")
        shot("island-10-whole", after: 2)
        tap("Close")
        shot("island-11-back", after: 2)
        // A finished task waters the tree and goes into the campfire.
        if app.buttons["Close"].firstMatch.exists { tap("Close") }
        app.buttons["Read more"].firstMatch.tap()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        for second in 0..<9 { shot("island-\(12 + second)-work", after: 1) }
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Campfire, 1 of 5'")).firstMatch.waitForExistence(timeout: 15))
        shot("island-21-one-of-five", after: 1)
    }

    /// The stand-in server from the test setup.
    @discardableResult
    private func server(_ path: String, body: String? = nil) async throws -> String {
        let port = ProcessInfo.processInfo.environment["PORT"] ?? "54987"
        var request = URLRequest(url: try XCTUnwrap(URL(string: "http://localhost:\(port)\(path)")))
        if let body {
            request.httpMethod = "POST"
            request.httpBody = Data(body.utf8)
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.setValue("Bearer x", forHTTPHeaderField: "Authorization")
        }
        return String(decoding: try await URLSession.shared.data(for: request).0, as: UTF8.self)
    }

    @MainActor
    func testKeepsACheckOffMadeOffline() async throws {
        launch(tab: "goals")
        let ring = app.buttons["Read more"].firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout: 10))
        func sent() async throws -> Int {
            let dump = try JSONSerialization.jsonObject(with: Data(try await server("/__dump").utf8)) as? [String: Any]
            let format = DateFormatter()
            format.dateFormat = "yyyy-MM-dd"
            let today = format.string(from: .now)
            return (dump?["goal_completions"] as? [[String: Any]])?.filter { $0["day"] as? String == today && $0["by_hand"] as? Bool == true }.count ?? 0
        }
        let before = try await sent()
        try await server("/__ctl?fail=1")
        addTeardownBlock { try await self.server("/__ctl?fail=0") }
        ring.tap()
        let done = ring.value as? String
        shot("offline-1-done", after: 2)
        app.terminate()
        app.launch()
        XCTAssertTrue(ring.waitForExistence(timeout: 10))
        XCTAssertEqual(ring.value as? String, done)
        shot("offline-2-reopened", after: 2)
        let still = try await sent()
        XCTAssertEqual(still, before)
        try await server("/__ctl?fail=0")
        XCUIDevice.shared.press(.home)
        app.activate()
        var after = before
        for _ in 0..<15 where after == before {
            try await Task.sleep(for: .seconds(1))
            after = try await sent()
        }
        XCTAssertEqual(after, before + 1)
    }

    /// Needs a stand-in without goals: no list, the line on Today, a first
    /// goal, then one that's been quiet.
    @MainActor
    func testStartsFromNothingAndPicksUpAgain() async throws {
        try XCTSkipIf(ProcessInfo.processInfo.environment["EMPTY"] == nil, "Run with no goals")
        launch(tab: "goals")
        shot("empty-1-goals", after: 3)
        tap("Timeline")
        // Only there around New Year and early in a season.
        if app.buttons["goalLine"].waitForExistence(timeout: 5) {
            shot("empty-2-line", after: 1)
            tap("goalLine")
            XCTAssertTrue(app.buttons["Stay in touch"].waitForExistence(timeout: 5))
            shot("empty-3-ideas", after: 1)
        }
        let user = "11111111-2222-4333-8444-555555555555", id = UUID().uuidString.lowercased()
        let format = ISO8601DateFormatter()
        format.formatOptions = [.withFullDate]
        let quiet = format.string(from: .now.addingTimeInterval(-14 * 86400))
        try await server("/rest/v1/goals", body: "{\"id\":\"\(id)\",\"user_id\":\"\(user)\",\"preset\":\"run\",\"name\":\"Run\",\"symbol\":\"figure.run\",\"color\":\"clay\",\"times_per_week\":3,\"weekdays\":[],\"counts\":[\"run\"],\"created_at\":\"\(quiet)T09:00:00Z\"}")
        try await server("/rest/v1/goal_completions", body: "{\"id\":\"\(UUID().uuidString.lowercased())\",\"goal_id\":\"\(id)\",\"user_id\":\"\(user)\",\"day\":\"\(quiet)\",\"by_hand\":true}")
        app.terminate()
        launch(tab: "goals")
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Run, '")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.staticTexts["Pick up from here?"].waitForExistence(timeout: 5))
        shot("empty-4-pick-up", after: 1)
        app.buttons["I did it today"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Pick up from here?"].waitForNonExistence(timeout: 5))
        shot("empty-5-back", after: 1)
    }

    @MainActor
    func testStartsAGoalThenEditsPausesAndDeletesIt() {
        launch(tab: "goals")
        XCTAssertTrue(app.buttons["New goal"].firstMatch.waitForExistence(timeout: 10))
        shot("goal-1-list", after: 1)
        app.buttons["New goal"].firstMatch.tap()
        shot("goal-2-ideas")
        tap("Cook at home")
        shot("goal-3-form")
        tap("5 days a week")
        tap("Start")
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        // The ring and the row beside it are both there. The row opens it.
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Cook at home, '")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.swipeUp()
        shot("goal-4-added")
        row.tap()
        shot("goal-5-detail")
        tap("Edit")
        XCTAssertTrue(app.navigationBars["Edit goal"].waitForExistence(timeout: 5))
        shot("goal-6-edit")
        app.navigationBars["Edit goal"].buttons["Cancel"].firstMatch.tap()
        tap("More")
        tap("Pause")
        shot("goal-7-paused")
        tap("More")
        shot("goal-8-menu")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete'")).firstMatch.tap()
        shot("goal-9-delete")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Delete'")).allElementsBoundByIndex.last?.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 5))
        shot("goal-10-gone")
    }

    @MainActor
    func testChecksOffFromCalendar() {
        launch(tab: "today")
        XCTAssertFalse(app.buttons["Read more"].waitForExistence(timeout: 4), "Today is for notes")
        tap("Calendar")
        let ring = app.buttons["Read more"].firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout: 10))
        shot("calendar-goal-1", after: 1)
        let before = ring.value as? String ?? ""
        ring.tap()
        shot("calendar-goal-2-done", after: 0.6)
        XCTAssertNotEqual(before, ring.value as? String ?? "")
        tap("Goals")
        shot("calendar-goal-3-watering", after: 3)
        tap("Calendar")
        ring.tap()
        tap("Write about it")
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 5))
        shot("calendar-goal-4-note", after: 1)
    }

    @MainActor
    func testPlansARunAndKeepsThePlan() {
        launch(tab: "goals")
        tap("New goal")
        tap("Run")
        app.swipeUp()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Want a plan?'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Make a plan"].waitForExistence(timeout: 5))
        shot("plan-1-questions")
        tap("A 5K")
        tap("Pick a date")
        shot("plan-2-date")
        app.swipeUp()
        tap("Brand new")
        shot("plan-3-more")
        tap("Make my plan")
        XCTAssertTrue(app.navigationBars["Your plan"].waitForExistence(timeout: 5))
        shot("plan-4-plan")
        app.swipeUp()
        shot("plan-5-plan-end")
        tap("Looks good")
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Your plan'")).firstMatch.waitForExistence(timeout: 5))
        shot("plan-6-form")
        tap("Start")
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow"]
        if allow.waitForExistence(timeout: 2) { allow.tap() }
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Run a 5K, '")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        app.swipeUp()
        row.tap()
        let card = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Week 1 of '")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        shot("plan-7-goal")
        card.tap()
        shot("plan-8-whole", after: 1.2)
        XCTAssertTrue(app.buttons["Change the plan"].firstMatch.exists)
        app.terminate()
        launch(tab: "calendar")
        // The race is a few months out, wherever the picker starts.
        for month in 1...4 {
            app.buttons["Next month"].firstMatch.tap()
            shot("plan-9-month-\(month)", after: 1.2)
        }
    }

    @MainActor
    func testCountsANoteTowardAGoal() {
        launch(tab: "goals")
        let ring = app.buttons["Learn a language"].firstMatch
        XCTAssertTrue(ring.waitForExistence(timeout: 10))
        let before = ring.value as? String ?? ""
        tap("Timeline")
        app.buttons["What's on your mind? Write a note"].firstMatch.tap()
        app.typeText("Twenty minutes of Spanish")
        app.swipeUp()
        shot("note-1-chips", after: 1)
        app.buttons.matching(NSPredicate(format: "label == 'Learn a language'")).allElementsBoundByIndex.first { $0.isHittable }?.tap()
        shot("note-2-picked")
        tap("Save")
        tap("Goals")
        XCTAssertTrue(ring.waitForExistence(timeout: 5))
        shot("note-3-counted", after: 1.5)
        XCTAssertNotEqual(ring.value as? String ?? "", before)
    }

    /// The answers come from a stand-in for the on-device model.
    @MainActor
    func testPlansAGoalInOwnWords() {
        launch(tab: "goals", ["-devPlanWriter"])
        tap("New goal")
        let field = app.textFields["Or write your own"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("Learn to sew\n")
        let plan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Want a plan?'")).firstMatch
        XCTAssertTrue(plan.waitForExistence(timeout: 5))
        app.swipeUp()
        plan.tap()
        shot("own-1-loading", after: 0.6)
        tap("I can sew a button")
        // One line didn't pass the wording check.
        XCTAssertFalse(app.buttons["Unlock your potential!"].exists)
        tap("Make gifts")
        shot("own-2-answers")
        tap("Make my plan")
        XCTAssertTrue(app.staticTexts["Straight lines on scrap fabric"].waitForExistence(timeout: 6) || app.navigationBars["Your plan"].exists)
        shot("own-3-plan", after: 1)
        tap("Make it gentler")
        shot("own-4-gentler")
        tap("Looks good")
        shot("own-5-form")
    }

    @MainActor
    func testLooksBackAndSailsToTheNextYear() {
        launch(tab: "goals", ["-devYearIsOver"])
        let card = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' island'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        shot("year-1-card", after: 4)
        card.tap()
        shot("year-2-done", after: 2)
        tap("See your year")
        shot("year-3-review", after: 2)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Choose goals for '")).firstMatch.tap()
        let sail = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Sail to '")).firstMatch
        XCTAssertTrue(sail.waitForExistence(timeout: 5))
        shot("year-3-choose", after: 1)
        sail.tap()
        shot("year-4-sailing", after: 2)
        shot("year-5-new", after: 4)
        tap("More")
        shot("year-6-menu")
        app.buttons.matching(NSPredicate(format: "label ENDSWITH ', 2027'")).firstMatch.tap()
        shot("year-7-visit", after: 3)
        XCTAssertTrue(app.buttons["Look back at 2027"].firstMatch.exists)
    }

    @MainActor
    func testLooksThroughProgress() {
        launch(tab: "progress", ["-devSeedHealthData"])
        // Health asks once per simulator.
        let turnOn = app.staticTexts["Turn On All"].firstMatch
        if turnOn.waitForExistence(timeout: 4) {
            turnOn.tap()
            tap("Allow")
        }
        XCTAssertTrue(app.staticTexts["Strength"].waitForExistence(timeout: 10))
        shot("progress-1-top", after: 4)
        tap("Squat")
        shot("progress-2-squat", after: 1.5)
        app.swipeUp()
        shot("progress-3-rest")
        for topic in ["Mood", "Sleep", "Books", "Workouts"] {
            // Finished books have their own card with a shelf.
            let start = topic == "Books" ? "label MATCHES '[0-9]+ books?,.*'" : "label BEGINSWITH '\(topic)'"
            let tile = app.buttons.matching(NSPredicate(format: start)).firstMatch
            XCTAssertTrue(tile.waitForExistence(timeout: 5), topic)
            tile.tap()
            XCTAssertTrue(app.navigationBars[topic].waitForExistence(timeout: 5))
            shot("progress-4-\(topic)", after: 1.2)
            if topic == "Sleep" {
                tap("Year")
                shot("progress-5-year")
            }
            app.navigationBars[topic].buttons.firstMatch.tap()
        }
        app.swipeDown()
        tap("All exercises")
        shot("progress-6-exercises", after: 1)
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Deadlift'")).firstMatch.tap()
        shot("progress-7-exercise", after: 2)
    }

    /// Taps around the island. `TEST_RUNNER_SKY` sets weather, season, hour.
    @MainActor
    func testLooksAroundTheIsland() {
        launch(tab: "goals")
        let card = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' island'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        shot("around-1-card", after: 5)
        card.tap()
        shot("around-2-home", after: 2.5)
        let screen = app.windows.firstMatch
        // The big tree, wherever the first goal's plot is in view.
        for (index, spot) in [(0.86, 0.47), (0.5, 0.42), (0.14, 0.5)].enumerated() {
            screen.coordinate(withNormalizedOffset: CGVector(dx: spot.0, dy: spot.1)).tap()
            shot("around-\(index + 3)-tap", after: 1.8)
            let closes = app.buttons.matching(NSPredicate(format: "label IN {'Close', 'Done'}")).allElementsBoundByIndex
            if closes.count > 1 { closes.last?.tap() }
        }
        screen.pinch(withScale: 2.4, velocity: 2)
        shot("around-6-close", after: 1)
        screen.pinch(withScale: 0.3, velocity: -2)
        screen.swipeLeft()
        shot("around-7-turned", after: 1)
    }

    /// The full screen moves like a map. Pinching or swiping down used to
    /// close it; only the X does.
    @MainActor
    func testMovesTheIslandLikeAMap() {
        launch(tab: "goals")
        let card = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' island'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        shot("map-0-goals", after: 4)
        card.tap()
        let find = app.buttons["Find your little person"].firstMatch
        XCTAssertTrue(find.waitForExistence(timeout: 5))
        shot("map-1-home", after: 2)
        let screen = app.windows.firstMatch
        func drag(_ from: (CGFloat, CGFloat), _ to: (CGFloat, CGFloat)) {
            let start = screen.coordinate(withNormalizedOffset: .init(dx: from.0, dy: from.1))
            start.press(forDuration: 0.05, thenDragTo: screen.coordinate(withNormalizedOffset: .init(dx: to.0, dy: to.1)))
        }
        func stays(_ name: String, line: UInt = #line) {
            shot("map-\(name)", after: 1.2)
            XCTAssertTrue(find.isHittable, "still open after \(name)", line: line)
        }
        screen.pinch(withScale: 0.3, velocity: -3)
        stays("2-out")
        screen.pinch(withScale: 0.4, velocity: -8)
        stays("3-out-again")
        screen.pinch(withScale: 3, velocity: 3)
        stays("4-in")
        drag((0.5, 0.3), (0.5, 0.65))
        stays("5-down")
        screen.swipeDown(velocity: .fast)
        stays("6-swiped-down")
        drag((0.01, 0.4), (0.8, 0.4))
        stays("7-from-the-edge")
        screen.rotate(.pi / 2, withVelocity: 2)
        stays("8-turned")
        find.tap()
        shot("map-9-person", after: 2.5)
        XCTAssertTrue(find.isSelected)
        drag((0.5, 0.4), (0.7, 0.45))
        XCTAssertFalse(find.isSelected)
        tap("Close")
        XCTAssertTrue(card.waitForExistence(timeout: 5))
        XCTAssertFalse(find.exists)
    }

    /// Out to the sign-in page and back. Its video gives way to
    /// the person's own.
    @MainActor
    func testSignsOutAndBackIn() {
        launch(tab: "goals")
        let card = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' island'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        let mine = card.label
        app.buttons["Profile and settings"].firstMatch.tap()
        let out = app.buttons["Sign Out"].firstMatch
        for _ in 0..<8 where !out.isHittable { app.swipeUp() }
        out.tap()
        XCTAssertTrue(app.staticTexts["Small days add up."].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Continue with Google"].isHittable)
        shot("welcome-1", after: 3)
        app.buttons["devSignInButton"].tap()
        XCTAssertTrue(card.waitForExistence(timeout: 12))
        XCTAssertEqual(card.label, mine)
        XCTAssertFalse(app.buttons["Sign Out"].exists)
        XCTAssertTrue(card.isHittable)
        shot("welcome-2-back", after: 2)
    }

    /// Every screen once, to look at in the dark or with large text.
    @MainActor
    func testShowsEveryScreen() {
        launch(tab: "goals", ["-devPlanWriter"])
        let card = app.buttons.matching(NSPredicate(format: "label ENDSWITH ' island'")).firstMatch
        XCTAssertTrue(card.waitForExistence(timeout: 10))
        shot("tour-01-goals", after: 4)
        tap("New goal")
        shot("tour-02-ideas")
        tap("Read more")
        shot("tour-03-form")
        let plan = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Want a plan?'")).firstMatch
        for _ in 0..<4 where !plan.isHittable { app.swipeUp() }
        plan.tap()
        shot("tour-04-questions")
        tap("Make my plan")
        shot("tour-05-plan", after: 1.2)
        tap("Looks good")
        app.navigationBars["New goal"].buttons.firstMatch.tap()
        app.navigationBars.buttons["Cancel"].firstMatch.tap()
        let row = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Run, '")).firstMatch
        for _ in 0..<4 where !row.isHittable { app.swipeUp() }
        row.tap()
        shot("tour-06-goal", after: 1)
        tap("Goals")
        for (index, tab) in ["Timeline", "Calendar", "Progress"].enumerated() {
            tap(tab)
            shot("tour-0\(index + 7)-\(tab)", after: 2.5)
        }
        let mood = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Mood'")).firstMatch
        for _ in 0..<6 where !mood.isHittable { app.swipeUp() }
        mood.tap()
        shot("tour-10-mood", after: 1.2)
        app.navigationBars["Mood"].buttons.firstMatch.tap()
        // Scrolling leaves only the current tab's button until it's tapped.
        if !app.buttons["Goals"].firstMatch.waitForExistence(timeout: 2) { tap("Progress") }
        tap("Goals")
        app.swipeDown()
        card.tap()
        shot("tour-11-island", after: 2)
    }
}
