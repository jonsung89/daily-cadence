import Foundation

/// What a book looks like: a cover from Open Library, the user's own photo of
/// it, or a plain one with the title when it has neither.
struct BookCover: Codable, Hashable {
    /// The cover's number at Open Library.
    var id: Int?
    /// The user's own picture as a small JPEG. It's kept with the note itself,
    /// so it goes wherever the note goes and is gone when the note is.
    var photo: Data?
    /// Width over height. Books come in all shapes, and a cover is never
    /// stretched into another one.
    var ratio: Double?

    /// Most paperbacks are close to this.
    static let usualRatio = 2.0 / 3

    /// What a book's card shows. Without a choice it's both.
    enum Shows: String, Codable, CaseIterable, Identifiable {
        case both, words, cover
        var id: Self { self }
        var title: String { rawValue.capitalized }
    }

    /// As big as it can be in this space, in its own shape.
    static func size(ratio: Double?, height: CGFloat, maxWidth: CGFloat) -> CGSize {
        let ratio = ratio.flatMap { $0.isFinite && $0 > 0 ? CGFloat($0) : nil } ?? CGFloat(usualRatio)
        let width = height * ratio
        return width <= maxWidth ? CGSize(width: width, height: height) : CGSize(width: maxWidth, height: maxWidth / ratio)
    }
}

/// A book found by its title.
struct BookMatch: Identifiable, Hashable {
    let id: String
    let title: String
    let author: String?
    let year: Int?
    let coverId: Int?
    let pages: Int?

    /// "Madeline Miller, 2018"
    var detail: String { [author, year.map { String($0) }].compactMap(\.self).joined(separator: ", ") }

    /// Reads Open Library's answer. A book without a title, or one that can't
    /// be read, doesn't cost the rest.
    static func matches(in data: Data) throws -> [BookMatch] {
        struct Answer: Decodable { let docs: [Doc] }
        struct Doc: Decodable {
            let match: BookMatch?
            enum CodingKeys: CodingKey { case key, title, author_name, first_publish_year, cover_i, number_of_pages_median }
            init(from decoder: Decoder) throws {
                guard let box = try? decoder.container(keyedBy: CodingKeys.self),
                      let key = try? box.decode(String.self, forKey: .key),
                      let title = try? box.decode(String.self, forKey: .title), !title.isEmpty else {
                    match = nil
                    return
                }
                func number(_ key: CodingKeys) -> Int? { (try? box.decode(Int.self, forKey: key)).flatMap { $0 > 0 ? $0 : nil } }
                match = BookMatch(
                    id: key, title: title, author: (try? box.decode([String].self, forKey: .author_name))?.first,
                    year: number(.first_publish_year), coverId: number(.cover_i), pages: number(.number_of_pages_median)
                )
            }
        }
        var seen: Set<String> = []
        return try JSONDecoder().decode(Answer.self, from: data).docs.compactMap(\.match).filter { seen.insert($0.id).inserted }
    }
}
