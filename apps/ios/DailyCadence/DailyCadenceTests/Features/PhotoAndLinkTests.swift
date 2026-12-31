import CoreGraphics
import Foundation
import Testing
@testable import DailyCadence

struct LinkAddressTests {
    @Test(arguments: [
        ("example.com", "https://example.com"),
        ("  lakeloop.example/map ", "https://lakeloop.example/map"),
        ("http://example.com/a?b=c#d", "http://example.com/a?b=c#d"),
        ("example.com:8080/x", "https://example.com:8080/x"),
        ("192.168.1.10/setup", "https://192.168.1.10/setup"),
    ])
    func completesWebAddresses(typed: String, full: String) {
        #expect(LinkAddress.complete(typed) == full)
    }

    @Test(arguments: [
        "", "hello", "two words.com", "3.5", "example.", ".com", "https://", "jon@example.com",
        "mailto:jon@example.com", "javascript:alert(1)", "ftp://example.com", "file:///etc/hosts", "1.2.3.400",
    ])
    func rejectsAnythingElse(typed: String) {
        #expect(LinkAddress.complete(typed) == nil)
    }
}

@MainActor
struct MediaGroupLayoutTests {
    private func photo(_ ratio: CGFloat, size: MediaBlockSize = .medium) -> TextBlock {
        .media(MediaPayload(kind: .image, data: Data(), aspectRatio: ratio), size: size)
    }

    @Test func cutoutMatchesThePhotosAndTheGapsBetweenThem() {
        let cutout = MediaGroupView.cutout(
            for: [photo(1, size: .large), photo(1.25, size: .large)], placement: MediaPlacement(layout: .wrap, side: .left)
        )
        #expect(cutout.side == .left)
        #expect(cutout.widthFraction == 0.54)
        // 200 wide: 200 + 10 + 160 tall.
        #expect(abs(200 / cutout.aspectRatio - 370) < 0.01)
    }

    @Test func cutoutLimitsVeryTallPhotos() {
        let cutout = MediaGroupView.cutout(for: [photo(0.4, size: .small)], placement: MediaPlacement(layout: .wrap))
        #expect(cutout.side == .right)
        #expect(cutout.widthFraction == 0.34)
        #expect(abs(cutout.aspectRatio - 0.75) < 0.001)
    }

    @Test func gridPutsTheOddOneFirst() {
        #expect(MediaGroupView.gridRows(1) == [0..<1])
        #expect(MediaGroupView.gridRows(4) == [0..<2, 2..<4])
        #expect(MediaGroupView.gridRows(5) == [0..<1, 1..<3, 3..<5])
    }

    @Test func croppingKeepsThePhotosPlaceAndSize() {
        let draft = NoteDraftStore()
        draft.insertMedia([photo(1).media!, photo(2).media!], size: .large)
        let id = draft.body.filter(\.isMedia)[1].id
        let cropped = MediaPayload(kind: .image, data: Data([1]), aspectRatio: 1.5)
        draft.replaceMedia(id: id, with: cropped)
        #expect(draft.mediaGroup(of: id).count == 2)
        #expect(draft.body.first { $0.id == id }?.kind == .media(cropped, size: .large))
    }
}
