import CoreGraphics
import Testing
@testable import DailyCadence

struct WideLayoutTests {
    @Test func boardsStayAtTwoColumnsOnAPhone() {
        // A small iPhone, a large one, a closed iPhone Duo, and one held upright.
        for width in [343.0, 416, 442, 645] { #expect(MasonryLayout.columns(fitting: width) == 2) }
    }

    @Test func boardsGetMoreColumnsWhereThereIsRoom() {
        #expect(MasonryLayout.columns(fitting: 919) == 3)
        #expect(MasonryLayout.columns(fitting: 1340) == 4)
        #expect(MasonryLayout.columns(fitting: 3000) == 4)
    }

    /// Switching Today to the board asks for this, and it used to crash.
    @Test func boardsCanBeMeasuredWithNoLimitOnTheWidth() {
        #expect(MasonryLayout.columns(fitting: .infinity) == 2)
    }

    @Test func onlyAWideSpaceFitsTwoPartsSideBySide() {
        #expect(!WideLayout.hasRoomForTwo(440))
        #expect(!WideLayout.hasRoomForTwo(669))
        // An iPhone on its side, and an open iPhone Duo.
        #expect(WideLayout.hasRoomForTwo(734))
        #expect(WideLayout.hasRoomForTwo(890))
    }
}
