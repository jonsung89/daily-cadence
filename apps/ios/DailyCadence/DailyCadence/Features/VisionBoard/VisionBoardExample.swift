#if DEBUG
import UIKit

/// Made-up pictures for the challenge preview. Never written to a file.
enum VisionBoardExample {
    private static let args = ProcessInfo.processInfo.arguments
    private static var pictures: [UUID: UIImage] = [:]

    static var showsBoard: Bool {
        guard !args.contains("-devBoardEmpty") else { return false }
        return ChallengeExample.page == "board" || ChallengeExample.page == "editor" || args.contains("-devBoard")
    }

    private static func value(_ flag: String) -> String? {
        args.firstIndex(of: flag).flatMap { args.dropFirst($0 + 1).first }
    }

    static var tool: BoardTool? { value("-devBoardTool").flatMap(BoardTool.init(rawValue:)) }
    static var writing: Bool { args.contains("-devBoardWriting") }
    static var selectText: Bool { writing || value("-devBoardSelect") == "text" }

    static func make(for challenge: UUID) -> VisionBoard {
        var board = VisionBoard(id: challenge, challengeId: challenge)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 6
        let renderer = UIGraphicsImageRenderer(size: CGSize(width: 100, height: 100), format: format)
        for index in 0..<12 {
            let photo = ChallengeDay.Photo(videoSeconds: index == 0 ? 6 : nil, aspect: 1)
            pictures[photo.id] = renderer.image { _ in draw(index) }
            board.items.append(.init(size: CGSize(width: 130, height: 211), kind: .photo(photo)))
        }
        board.arrange(.collage)
        func place(_ kind: VisionBoard.Kind, _ x: Double, _ y: Double, _ w: Double, _ h: Double, _ turn: Double) {
            let size = if case .words(let words) = kind { words.size } else { CGSize(width: w, height: h) }
            board.items.append(.init(center: CGPoint(x: x + w / 2, y: y + h / 2), size: size,
                                     rotation: turn, kind: kind))
        }
        place(.sticker(.torn), 42, 356, 306, 118, -2)
        place(.words(.init(text: "feel strong again", look: .hand, fontSize: 40)), 40, 585, 274, 69, -7)
        place(.words(.init(text: "read every night", look: .italic, color: 0x8F2848, box: true, fontSize: 25)), 168, 244, 214, 56, 3)
        place(.sticker(.day), 272, 626, 104, 104, 6)
        place(.sticker(.heart), 30, 244, 58, 58, -12)
        let points = [CGPoint(x: 50, y: 660), CGPoint(x: 110, y: 650), CGPoint(x: 190, y: 648), CGPoint(x: 268, y: 636)]
        if let line = VisionBoard.Item.drawing(points, color: 0xFFF8F6, width: 6) { board.items.append(line) }
        return board
    }

    static func image(_ id: UUID) -> UIImage? { pictures[id] }

    private static func draw(_ index: Int) {
        let berry: UInt32 = 0x8F2848, pink: UInt32 = 0xF2B5C4, blush: UInt32 = 0xF4BFCC, white: UInt32 = 0xFFFFFF
        func rect(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat, _ color: UInt32, _ radius: CGFloat = 0) {
            UIColor(hex: color).setFill()
            UIBezierPath(roundedRect: CGRect(x: x, y: y, width: w, height: h), cornerRadius: radius).fill()
        }
        func circle(_ x: CGFloat, _ y: CGFloat, _ r: CGFloat, _ color: UInt32) {
            rect(x - r, y - r, 2 * r, 2 * r, color, r)
        }
        func shape(_ coordinates: [CGFloat], _ color: UInt32, _ width: CGFloat = 0) {
            let path = UIBezierPath()
            path.move(to: CGPoint(x: coordinates[0], y: coordinates[1]))
            for i in stride(from: 2, to: coordinates.count, by: 2) {
                path.addLine(to: CGPoint(x: coordinates[i], y: coordinates[i + 1]))
            }
            if width > 0 {
                UIColor(hex: color).setStroke()
                path.lineCapStyle = .round
                path.lineWidth = width
                path.stroke()
            } else {
                UIColor(hex: color).setFill()
                path.fill()
            }
        }
        let backgrounds: [UInt32] = [blush, 0xE9D6C8, 0xF7CCD6, 0xEAD8CB, 0xF8D9E0, 0xE9D6C8,
                                     0xF7CCD6, 0xDFD3E2, 0xE3DCCF, 0xF8D9E0, blush, 0xF4DCD4]
        rect(0, 0, 100, 100, backgrounds[index])
        switch index {
        case 0:
            circle(50, 66, 15, 0xFFF1D2)
            for (level, color) in [(62, UInt32(0xCA7891)), (78, UInt32(0xAF4C69))] {
                let wave = UIBezierPath()
                wave.move(to: CGPoint(x: 0, y: level))
                for x in stride(from: 0, to: 100, by: 20) {
                    wave.addQuadCurve(to: CGPoint(x: x + 20, y: level),
                                      controlPoint: CGPoint(x: x + 10, y: level + (x % 40 == 0 ? 5 : -5)))
                }
                wave.addLine(to: CGPoint(x: 100, y: 100))
                wave.addLine(to: CGPoint(x: 0, y: 100))
                UIColor(hex: color).setFill()
                wave.fill()
            }
        case 1, 7, 11:
            rect(27, 19, 46, 105, index == 7 ? 0xF4EFF5 : 0xF8F1ED, 23)
            circle(50, 30, 5, 0x4A2A24)
            circle(50, 39, 7.5, 0x4A2A24)
            shape([39,50,45,47,55,47,61,50,58,68,42,68], index == 1 ? white : index == 7 ? pink : 0x5D4A66)
            shape([42,67,58,67,61,100,51,100,50,80,49,100,39,100], index == 1 ? berry : index == 7 ? 0x3B2A35 : pink)
            shape([39,51,34,68], 0xDCA88E, 4.5)
            shape([61,51,66,68], 0xDCA88E, 4.5)
        case 2:
            rect(0, 74, 100, 26, blush)
            shape([33,26,67,26,62,82,38,82], 0xFFF4F6)
            shape([35,42,65,42,61.5,80,38.5,80], 0xA9BD7E)
            shape([35,42,65,42,64,53,55,54,46,52,36,54], 0xE6EAD0)
            shape([54,12,48,56], berry, 3.5)
        case 3:
            rect(0, 0, 100, 58, 0xF6E9E2)
            rect(10, 66, 68, 9, pink, 4)
            circle(82, 66, 11, 0xCA7891)
            circle(82, 66, 5, berry)
            rect(18, 52, 26, 14, white, 4)
            rect(62, 0, 22, 40, white)
            shape([73,0,73,40], 0xEAD8CB, 2)
            shape([62,20,84,20], 0xEAD8CB, 2)
        case 4:
            for x: CGFloat in [29, 50, 71] {
                let y: CGFloat = x == 50 ? 30 : 40
                shape([x,y+8,40+x/5,80], 0x8AA376, 3.5)
                shape([x-11,y,x-5,y+5,x,y-3,x+5,y+5,x+11,y,x+10,y+12,x,y+15,x-10,y+12], pink)
            }
            shape([36,74,64,74,60,100,40,100], white)
        case 5:
            circle(50, 52, 38, white)
            circle(50, 52, 31, 0x8FAE73)
            shape([26,44,38,32,56,40,44,52], 0xB9CF95)
            shape([50,66,62,50,76,56,66,70], 0x6F9159)
            circle(40, 62, 7, 0xDD6A62)
            circle(62, 40, 7, 0xDD6A62)
            circle(38, 40, 5, 0xF4D98D)
            circle(58, 58, 8, white)
            circle(58, 58, 4, 0xF0B64D)
        case 6:
            shape([50,30,34,23,10,26,10,74,34,71,50,78,66,71,90,74,90,26,66,23], 0xFFFAF6)
            shape([50,30,50,78], 0xDCBFB8, 2)
            for y: CGFloat in [38, 48, 58] {
                shape([18,y,30,y-1,42,y+2], 0xD9B9B4, 2)
                shape([82,y,70,y-1,58,y+2], 0xD9B9B4, 2)
            }
        case 8:
            rect(0, 72, 100, 28, 0xCFC4B2)
            shape([14,46,25,50,34,42,44,44,58,57,82,64,87,70,84,76,16,76], white)
            rect(14, 70, 72, 10, pink, 3)
            for n: CGFloat in [0, 1, 2] { shape([44+n*8,48+n*6,37+n*8,54+n*6], pink, 3) }
        case 9:
            rect(0, 78, 100, 22, blush)
            rect(36, 32, 28, 56, pink, 9)
            rect(40, 20, 20, 14, berry, 4)
            shape([45,20,45,13,55,13,55,20], berry, 3)
            shape([43,44,43,76], blush, 4)
        default:
            rect(22, 16, 52, 68, 0xFFFAF7, 4)
            for y: CGFloat in [32, 42, 52] { shape([32,y,y == 52 ? 56 : 64,y], 0xD6A9B2, 2.5) }
            shape([32,16,32,84], 0xF0D3D7, 2)
            shape([84,24,62,74,60,83,67,77,89,27], berry)
        }
    }
}
#endif
