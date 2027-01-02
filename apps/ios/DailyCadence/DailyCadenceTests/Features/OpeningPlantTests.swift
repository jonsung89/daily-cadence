import Testing
@testable import DailyCadence

@MainActor
struct OpeningPlantTests {
    @Test func staysForItsShortestTimeOrUntilTheAppIsReady() {
        #expect(!OpeningPlant.isDone(after: 0.6, isReady: true, isSignedIn: true))
        #expect(OpeningPlant.isDone(after: 0.7, isReady: true, isSignedIn: true))
        #expect(!OpeningPlant.isDone(after: 5, isReady: false, isSignedIn: false))
    }

    @Test func goesStraightToTheSignInPage() {
        #expect(OpeningPlant.isDone(after: 0, isReady: true, isSignedIn: false))
    }
}
