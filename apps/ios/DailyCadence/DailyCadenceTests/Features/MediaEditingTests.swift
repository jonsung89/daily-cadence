import CoreGraphics
import Testing
@testable import DailyCadence

@MainActor
struct MediaEditingTests {
    private let image = CGRect(x: 20, y: 100, width: 300, height: 200)

    @Test(arguments: [PhotoCropCorner.topLeft, .topRight, .bottomLeft, .bottomRight])
    func lockedCropKeepsItsRatioAtTheEdges(_ corner: PhotoCropCorner) {
        let start = CGRect(x: 120, y: 150, width: 80, height: 80)
        for distance in [CGFloat](arrayLiteral: -500, -40, 40, 500) {
            for ratio in [1, 4.0 / 5, 16.0 / 9] as [CGFloat] {
                let crop = corner.resizing(
                    start, by: CGSize(width: distance, height: distance / 3), in: image, ratio: ratio, minimum: 60
                )
                #expect(abs(crop.width / crop.height - ratio) < 0.001, "\(corner) \(distance) \(ratio): \(crop)")
                #expect(image.insetBy(dx: -0.01, dy: -0.01).contains(crop))
                #expect(min(crop.width, crop.height) >= 59.9)
            }
        }
    }

    @Test func freeCropStaysInsideTheImage() {
        let start = CGRect(x: 120, y: 150, width: 80, height: 80)
        let crop = PhotoCropCorner.bottomRight.resizing(
            start, by: CGSize(width: 900, height: 900), in: image, ratio: nil, minimum: 60
        )
        #expect(image.contains(crop))
    }

    @Test func trimWindowSlidesPastTheLongestClip() {
        let limits = VideoTrimLimits(duration: 180, shortest: 1, longest: 60)
        #expect(limits.movingEnd(to: 100, start: 0) == 40...100, "The start comes along")
        #expect(limits.movingStart(to: 20, end: 100) == 20...80, "The end comes along")
        #expect(limits.movingEnd(to: 30, start: 0) == 0...30)
        #expect(limits.movingEnd(to: 500, start: 0) == 120...180)
        #expect(limits.movingStart(to: 99.9, end: 100) == 99...100, "Never shorter than a second")
        #expect(limits.movingStart(to: -5, end: 40) == 0...40)
    }

    @Test func zoomedPhotoCannotBeDraggedAway() {
        let size = CGSize(width: 400, height: 300)
        let far = CGSize(width: 5000, height: -5000)
        #expect(ImageMediaContent.clampedOffset(far, scale: 2, in: size) == CGSize(width: 200, height: -150))
        #expect(ImageMediaContent.clampedOffset(far, scale: 1, in: size) == .zero)
    }
}
