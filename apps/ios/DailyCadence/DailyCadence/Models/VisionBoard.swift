import CoreGraphics
import Foundation
import Supabase

/// A board of photos, words, stickers and drawing. Made for a challenge, or
/// by itself. Places are on a 390 by 844 page and scaled to fit.
nonisolated struct VisionBoard: Identifiable, Hashable, Codable, Sendable {
    static let width = 390.0, height = 844.0

    var id = UUID()
    /// `nil` when it isn't for a challenge.
    var challengeId: UUID?
    var deletedAt: Date?
    /// Unlike clearing a board, deleting its challenge can't be undone.
    var challengeDeleted = false
    var changedAt: Date = .now
    var items: [Item] = []
    var background: UInt32?
    var layout: Layout = .collage

    enum Layout: String, Codable, CaseIterable { case collage, magazine, polaroids }
    enum Look: String, Codable, CaseIterable { case serif, italic, hand, poster, typed }
    enum Sticker: String, Codable, CaseIterable {
        case day = "Day count", ring = "Today’s ring", heart = "Heart", star = "Star", tape = "Tape", torn = "Torn paper"

        var size: CGSize {
            switch self {
            case .day: CGSize(width: 110, height: 110)
            case .ring: CGSize(width: 112, height: 112)
            case .heart, .star: CGSize(width: 80, height: 80)
            case .tape: CGSize(width: 130, height: 34)
            case .torn: CGSize(width: 306, height: 118)
            }
        }
    }

    struct Words: Hashable, Codable {
        var text: String
        var look: Look = .serif
        var color: UInt32 = 0xFFF8F6
        var box = false
        var fontSize: Double = 44
    }

    struct Stroke: Hashable, Codable {
        var color: UInt32
        var width: Double
        /// Relative to the top left of this stroke, before turning or scaling.
        var points: [CGPoint]
    }

    enum Kind: Hashable, Codable {
        case photo(ChallengeDay.Photo)
        case words(Words)
        case sticker(Sticker)
        case stroke(Stroke)
    }

    struct Item: Identifiable, Hashable, Codable {
        var id = UUID()
        var center = CGPoint(x: 195, y: 380)
        var size: CGSize
        /// Degrees clockwise.
        var rotation = 0.0
        var scale = 1.0
        var framed = false
        var kind: Kind

        var photo: ChallengeDay.Photo? {
            if case .photo(let photo) = kind { return photo }
            return nil
        }

        /// Uploads and rounded server dates aren't edits to a photo layer.
        fileprivate func unchanged(from original: Item?) -> Bool {
            guard var original else { return false }
            if let photo, photo.id == original.photo?.id { original.kind = kind }
            return self == original
        }
    }

    var photos: [ChallengeDay.Photo] { items.compactMap(\.photo) }
    var isEmpty: Bool { items.isEmpty && unknown.isEmpty }

    /// Leave newer kinds in their original places when saving on this phone.
    private var unknown: [Int: AnyJSON] = [:]

    mutating func appendNewItems(from draft: Self) {
        let existing = Set(items.map(\.id)), offset = items.count + unknown.count
        items += draft.items.filter { !existing.contains($0.id) }
        for (index, value) in draft.unknown { unknown[offset + index] = value }
    }

    /// Both phones edited the same page. Compare each layer with the last
    /// shared copy before using the board dates to break ties.
    func joined(with other: Self, since base: Self) -> Self {
        let newer = changedAt > other.changedAt
        func choose<T: Equatable>(_ mine: T, _ theirs: T, _ original: T) -> T {
            if mine == original { return theirs }
            return theirs == original || newer ? mine : theirs
        }
        let mine = Dictionary(uniqueKeysWithValues: items.map { ($0.id, $0) })
        let theirs = Dictionary(uniqueKeysWithValues: other.items.map { ($0.id, $0) })
        let original = Dictionary(uniqueKeysWithValues: base.items.map { ($0.id, $0) })
        var layers: [UUID: Item] = [:]
        for id in Set(mine.keys).union(theirs.keys) {
            switch (mine[id], theirs[id]) {
            case (let a?, let b?):
                let keepMine = !a.unchanged(from: original[id]) && (newer || b.unchanged(from: original[id]))
                var item = keepMine ? a : b
                if var photo = b.photo, let local = a.photo, local.id == photo.id {
                    photo.full = photo.full ?? local.full
                    photo.thumbnail = photo.thumbnail ?? local.thumbnail
                    item.kind = .photo(photo)
                }
                layers[id] = item
            case (let item?, nil), (nil, let item?):
                // An addition or an edit survives a removal.
                if !item.unchanged(from: original[id]) { layers[id] = item }
            default: break
            }
        }

        // Adding a layer doesn't count as reordering the ones already there.
        let common = Set(original.keys).intersection(mine.keys).intersection(theirs.keys)
        let left = items.map(\.id), right = other.items.map(\.id)
        let before = base.items.map(\.id).filter(common.contains)
        let preferLeft = left.filter(common.contains) != before && (newer || right.filter(common.contains) == before)
        let order = (preferLeft ? left : right).filter { layers[$0] != nil }
        let anchors = Set(order)
        var previous: UUID? = common.isEmpty ? order.last : nil
        var extra: [UUID?: [Item]] = [:]
        for id in (preferLeft ? right : left) {
            if anchors.contains(id) { previous = id }
            else if let item = layers[id] { extra[previous, default: []].append(item) }
        }
        var result = other
        result.items = extra[nil] ?? []
        for id in order {
            if let item = layers[id] { result.items.append(item) }
            if let additions = extra[id] { result.items += additions }
        }
        result.background = choose(background, other.background, base.background)
        result.layout = choose(layout, other.layout, base.layout)
        result.unknown = choose(unknown, other.unknown, base.unknown)
        result.deletedAt = result.isEmpty ? (deletedAt ?? other.deletedAt) : nil
        return result
    }

    init(id: UUID = UUID(), challengeId: UUID? = nil, deletedAt: Date? = nil, changedAt: Date = .now) {
        (self.id, self.challengeId, self.deletedAt, self.changedAt) = (id, challengeId, deletedAt, changedAt)
    }

    private enum CodingKeys: CodingKey { case id, challengeId, deletedAt, challengeDeleted, changedAt, items, background, layout }

    init(from decoder: Decoder) throws {
        let box = try decoder.container(keyedBy: CodingKeys.self)
        id = try box.decode(UUID.self, forKey: .id)
        challengeId = try box.decodeIfPresent(UUID.self, forKey: .challengeId)
        deletedAt = try box.decodeIfPresent(Date.self, forKey: .deletedAt)
        challengeDeleted = (try? box.decode(Bool.self, forKey: .challengeDeleted)) ?? false
        if let seconds = try? box.decode(Double.self, forKey: .changedAt) {
            changedAt = Date(timeIntervalSinceReferenceDate: seconds)
        } else {
            changedAt = try box.decode(Date.self, forKey: .changedAt)
        }
        background = try? box.decode(UInt32.self, forKey: .background)
        layout = (try? box.decode(Layout.self, forKey: .layout)) ?? .collage
        guard box.contains(.items) else { return }
        var list = try box.nestedUnkeyedContainer(forKey: .items)
        var ids = Set<UUID>()
        while !list.isAtEnd {
            let index = list.currentIndex
            let value = try list.superDecoder()
            if let item = try? Item(from: value), item.size.width > 0, item.size.height > 0,
               item.scale > 0, ids.insert(item.id).inserted {
                items.append(item)
            } else {
                unknown[index] = try AnyJSON(from: value)
            }
        }
    }

    func encode(to encoder: Encoder) throws {
        var box = encoder.container(keyedBy: CodingKeys.self)
        try box.encode(id, forKey: .id)
        try box.encodeIfPresent(challengeId, forKey: .challengeId)
        try box.encodeIfPresent(deletedAt, forKey: .deletedAt)
        if challengeDeleted { try box.encode(true, forKey: .challengeDeleted) }
        // Keep sub-millisecond order even when the server formats dates as strings.
        try box.encode(changedAt.timeIntervalSinceReferenceDate, forKey: .changedAt)
        try box.encodeIfPresent(background, forKey: .background)
        try box.encode(layout, forKey: .layout)
        var list = box.nestedUnkeyedContainer(forKey: .items)
        var next = 0
        for index in unknown.keys.sorted() {
            while next < items.count && list.count < index {
                try list.encode(items[next])
                next += 1
            }
            try list.encode(unknown[index])
        }
        for item in items.dropFirst(next) { try list.encode(item) }
    }
}

/// What the day stickers on a board show. It's looked up when the board is
/// drawn, so they stay up to date.
struct VisionBoardFacts: Hashable {
    var dayNumber = 1
    var length = 75
    var tasksDone = 0
    var tasks = 6
    /// `nil` until today is done.
    var mark: ChallengeDay.Mark?
    var color = ChallengeColor.pink
    var name = "75 Hard"
    /// "January 4 to March 19"
    var dates = ""
}
