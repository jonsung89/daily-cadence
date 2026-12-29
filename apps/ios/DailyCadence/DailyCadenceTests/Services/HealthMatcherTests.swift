import Foundation
import Testing
@testable import DailyCadence

/// Which note a recorded workout belongs to. A mistake here shows up as two
/// cards for one workout, or numbers on the wrong one.
struct HealthMatcherTests {

    private let morning = Date(timeIntervalSince1970: 1_800_000_000)

    private func at(_ minutes: Double) -> Date { morning.addingTimeInterval(minutes * 60) }

    private func recording(
        _ from: Double, _ to: Double, _ name: String = "Strength", by source: String = "Apple Watch",
        heartRate: Double? = nil, kcal: Double? = nil
    ) -> HealthWorkout {
        HealthWorkout(
            id: UUID(), activityName: name, systemImage: "dumbbell", start: at(from), end: at(to),
            energyKcal: kcal, distanceMeters: nil, sourceName: source, isFromWatch: source == "Apple Watch",
            averageHeartRate: heartRate, maxHeartRate: heartRate.map { $0 + 30 }
        )
    }

    private func logged(at start: Double, minutes: Int? = nil) -> MockNote {
        MockNote(
            occurredAt: at(start), type: .workout, content: .text(title: "Leg day"),
            workoutEntries: [WorkoutEntry(name: "Squat", sets: [WorkoutSet(reps: 5, weightKg: 80)])],
            workoutDurationSeconds: minutes.map { $0 * 60 }
        )
    }

    private func plan(_ workouts: [HealthWorkout], _ notes: [MockNote], known: Set<String>? = nil) -> HealthMatcher.Plan {
        HealthMatcher.plan(
            sessions: HealthMatcher.sessions(from: workouts), notes: notes,
            knownIds: known ?? Set(notes.compactMap(\.healthImportUUID))
        )
    }

    // MARK: - Two devices

    @Test func twoDevicesRecordingOneWorkoutAreOneSession() throws {
        let watch = recording(0, 46, kcal: 210)
        let whoop = recording(-2, 48, "Workout", by: "WHOOP", heartRate: 131, kcal: 260)
        let sessions = HealthMatcher.sessions(from: [whoop, watch])
        let session = try #require(sessions.first)
        #expect(sessions.count == 1)
        #expect(session.activityName == "Strength")
        #expect(session.summary.source == "Apple Watch, WHOOP")
        #expect(session.summary.kcal == 210 && session.summary.averageHeartRate == 131)
    }

    @Test func aWarmUpWalkInsideALongerRecordingStaysSeparate() {
        let sessions = HealthMatcher.sessions(from: [
            recording(0, 10, "Walk"), recording(10, 60), recording(0, 60, by: "WHOOP"),
        ])
        #expect(sessions.map(\.recordings.count).sorted() == [1, 2])
    }

    @Test func oneDeviceNeverMergesWithItself() {
        #expect(HealthMatcher.sessions(from: [recording(0, 40), recording(5, 45)]).count == 2)
    }

    // MARK: - Finding the note

    @Test func aLoggedWorkoutGetsTheSessionInsteadOfASecondCard() throws {
        let note = logged(at: 5, minutes: 40)
        let result = plan([recording(0, 46, heartRate: 130)], [note])
        #expect(result.imports.isEmpty && result.redundant.isEmpty)
        let link = try #require(result.links.first)
        let linked = HealthMatcher.linked(link.note, to: link.session)
        #expect(linked.id == note.id && linked.details?.health?.averageHeartRate == 130)
        #expect(linked.healthImportUUID == link.session.id)
        // The user's own times stay.
        #expect(linked.occurredAt == note.occurredAt && linked.workoutDurationSeconds == 2400)
        #expect(linked.workoutEntries == note.workoutEntries)
    }

    @Test func aWorkoutLoggedAfterwardsWithoutAnEndTakesTheSessionsTimes() throws {
        let result = plan([recording(0, 46)], [logged(at: 55)])
        let link = try #require(result.links.first)
        let linked = HealthMatcher.linked(link.note, to: link.session)
        #expect(linked.occurredAt == at(0) && linked.workoutDurationSeconds == 46 * 60)
    }

    @Test(arguments: [-16.0, 107.0]) func tooFarApartIsAnotherWorkout(start: Double) {
        let result = plan([recording(0, 46)], [logged(at: start)])
        #expect(result.links.isEmpty && result.imports.count == 1)
    }

    @Test func theWalkToTheGymIsNotTheWorkout() {
        let result = plan([recording(-20, -5, "Walk"), recording(0, 46)], [logged(at: 2)])
        #expect(result.links.map(\.session.activityName) == ["Strength"])
        #expect(result.imports.map(\.activityName) == ["Walk"])
    }

    @Test func eachSessionGoesToItsClosestWorkout() {
        let first = logged(at: 1, minutes: 30), second = logged(at: 41, minutes: 30)
        let result = plan([recording(40, 70, "Run"), recording(0, 30)], [second, first])
        let pairs = Dictionary(uniqueKeysWithValues: result.links.map { ($0.note.id, $0.session.activityName) })
        #expect(pairs == [first.id: "Strength", second.id: "Run"])
    }

    @Test func notesThatAreNotWorkoutsAreLeftAlone() {
        let mood = MockNote(occurredAt: at(10), type: .mood, content: .text(title: "Good"))
        #expect(plan([recording(0, 46)], [mood]).links.isEmpty)
    }

    // MARK: - Cards made earlier

    @Test func aCardImportedBeforeTheWorkoutWasLoggedIsFoldedIn() throws {
        let workout = recording(0, 46)
        let card = HealthAutoImporter.note(for: try #require(HealthMatcher.sessions(from: [workout]).first))
        let note = logged(at: 2, minutes: 44)
        let result = plan([workout], [card, note])
        #expect(result.links.map(\.note.id) == [note.id])
        #expect(result.redundant.map(\.id) == [card.id])
        #expect(result.imports.isEmpty)
    }

    @Test func aCardTheUserWroteOnIsNeverRemoved() throws {
        let workout = recording(0, 46)
        var card = HealthAutoImporter.note(for: try #require(HealthMatcher.sessions(from: [workout]).first))
        card.content = .text(title: "Strength", message: AttributedString("Felt great"))
        #expect(plan([workout], [card, logged(at: 2, minutes: 44)]).redundant.isEmpty)
    }

    @Test func anOlderCardsTextBecomesNumbers() throws {
        let workout = recording(0, 46, heartRate: 128, kcal: 210)
        let card = MockNote(
            occurredAt: at(0), type: .activity,
            content: .text(title: "Strength", message: AttributedString("46 min · 210 kcal · via Jon’s Apple Watch")),
            tags: ["apple-health"], healthImportUUID: workout.healthId
        )
        let link = try #require(plan([workout], [card]).links.first)
        let linked = HealthMatcher.linked(link.note, to: link.session)
        #expect(linked.timelineMessage == nil && linked.details?.health?.kcal == 210)
        #expect(linked.workoutDurationSeconds == nil && HealthMatcher.isUntouchedImport(linked))
    }

    @Test func aDeletedCardStaysDeleted() {
        let workout = recording(0, 46)
        #expect(plan([workout], [], known: [workout.healthId]) == .init())
    }

    @Test func aSecondDevicesLateRecordingIsNotANewCard() {
        let watch = recording(0, 46), whoop = recording(0, 47, by: "WHOOP")
        #expect(plan([watch, whoop], [], known: [watch.healthId]).imports.isEmpty)
    }

    // MARK: - Running again

    @Test func nothingChangesTheSecondTime() throws {
        let workouts = [recording(0, 46, heartRate: 130)]
        let link = try #require(plan(workouts, [logged(at: 0)]).links.first)
        let linked = HealthMatcher.linked(link.note, to: link.session)
        #expect(plan(workouts, [linked]) == .init())
        let card = HealthAutoImporter.note(for: link.session)
        #expect(plan(workouts, [card]) == .init())
    }

    @Test func heartRateThatArrivesLateIsAdded() throws {
        var workout = recording(0, 46)
        let link = try #require(plan([workout], [logged(at: 0)]).links.first)
        let linked = HealthMatcher.linked(link.note, to: link.session)
        workout.averageHeartRate = 127
        let again = try #require(plan([workout], [linked]).links.first)
        #expect(HealthMatcher.linked(again.note, to: again.session).details?.health?.averageHeartRate == 127)
    }

    @Test(arguments: [true, false]) func numbersTheUserRemovedStayOff(wasSaved: Bool) {
        let workout = recording(0, 46, heartRate: 130)
        var note = logged(at: 0, minutes: 46)
        note.details = NoteDetails(healthHidden: true)
        if wasSaved { note.healthImportUUID = workout.healthId }
        #expect(plan([workout], [note]).links.isEmpty)
    }

    // MARK: - Editing and sleep

    @Test @MainActor func editingAMatchedWorkoutKeepsItsNumbers() throws {
        let link = try #require(plan([recording(0, 46, heartRate: 130)], [logged(at: 0)]).links.first)
        let linked = HealthMatcher.linked(link.note, to: link.session)
        let draft = NoteDraftStore()
        draft.populate(from: linked)
        draft.title = "Heavy leg day"
        let saved = try #require(draft.makeNote(from: linked, defaultDate: at(0)))
        #expect(saved.details?.health == linked.details?.health && saved.healthImportUUID == linked.healthImportUUID)
    }

    @Test @MainActor func pickingASessionLinksIt() throws {
        let session = try #require(HealthMatcher.sessions(from: [recording(0, 46)]).first)
        let draft = NoteDraftStore()
        draft.selectedType = .workout
        draft.title = "Evening workout"
        draft.details.health = session.summary
        #expect(draft.makeNote(defaultDate: at(0))?.healthImportUUID == session.id)
    }

    @Test @MainActor func takingNumbersOffAnEmptyDraftIsNothingToSave() {
        let draft = NoteDraftStore()
        draft.details.healthHidden = true
        #expect(!draft.canSave)
    }

    @Test func aNightLeavesOutNapsAndTimeAwake() throws {
        let samples = [
            HealthMath.SleepSample(start: at(0), end: at(200), sourceId: "oura", isAsleep: true),
            HealthMath.SleepSample(start: at(200), end: at(220), sourceId: "oura", isAsleep: false),
            HealthMath.SleepSample(start: at(220), end: at(420), sourceId: "oura", isAsleep: true),
            HealthMath.SleepSample(start: at(10), end: at(300), sourceId: "watch", isAsleep: true),
            HealthMath.SleepSample(start: at(700), end: at(740), sourceId: "oura", isAsleep: true),
        ]
        var calendar = Calendar(identifier: .gregorian)
        // Midnight falls so that the night and the nap share a day.
        calendar.timeZone = try #require(TimeZone(secondsFromGMT: -8 * 3600))
        let nights = HealthMath.nights(samples, calendar: calendar)
        #expect(nights.values.contains(HealthNight(minutes: 400, wokeUp: at(420))))
    }
}
