import Foundation
import OSLog

/// The terms or the privacy policy, read from `Resources/legal.json`.
///
/// The web pages in `docs/legal/` are made from the same file, by
/// `docs/legal/build.py`. Run it after changing the text.
nonisolated struct LegalDocument: Decodable, Identifiable, Sendable {
    enum Kind: String, Decodable, CaseIterable, Identifiable, Sendable {
        case terms, privacy

        var id: Self { self }
        var title: String {
            switch self {
            case .terms: "Terms"
            case .privacy: "Privacy policy"
            }
        }
    }

    /// Shown in this order: paragraphs, points, closing.
    struct Section: Decodable, Sendable {
        let heading: String
        let paragraphs: [String]?
        let points: [String]?
        let closing: String?
    }

    let id: Kind
    let title: String
    let intro: String
    let sections: [Section]
}

nonisolated struct LegalLibrary: Decodable, Sendable {
    /// The day the text last changed, as "2026-12-31".
    let updated: String
    let documents: [LegalDocument]

    static let shared = load()

    func document(_ kind: LegalDocument.Kind) -> LegalDocument? {
        documents.first { $0.id == kind }
    }

    var updatedDay: Date? {
        try? Date(updated, strategy: Date.ISO8601FormatStyle(timeZone: .current).year().month().day())
    }

    static func load(from bundle: Bundle = .main) -> LegalLibrary? {
        do {
            guard let url = bundle.url(forResource: "legal", withExtension: "json") else { throw CocoaError(.fileNoSuchFile) }
            return try JSONDecoder().decode(LegalLibrary.self, from: Data(contentsOf: url))
        } catch {
            Logger(subsystem: "com.jonsung.DailyCadence", category: "Legal").error("Couldn't read legal.json: \(error.localizedDescription)")
            return nil
        }
    }
}
