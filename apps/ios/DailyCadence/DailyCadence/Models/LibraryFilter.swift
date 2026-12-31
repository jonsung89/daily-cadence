import Foundation

/// What Library shows: notes whose text has every word of the search, of any
/// of the chosen types, with all of the chosen tags. Each choice narrows the
/// one before it, so "korean" and then #spicy finds the spicy Korean recipes.
struct LibraryFilter: Equatable {
    var query = ""
    var types: Set<NoteType> = []
    var tags: Set<String> = []

    var isActive: Bool { !words.isEmpty || !types.isEmpty || !tags.isEmpty }

    /// A note with its searchable text worked out once, not per keystroke.
    struct Entry: Identifiable {
        let note: MockNote
        let searchText: String
        var id: UUID { note.id }

        init(_ note: MockNote) {
            self.note = note
            searchText = LibraryFilter.normalized(LibraryFilter.text(of: note))
        }
    }

    struct Results {
        var notes: [MockNote] = []
        /// Types the user could switch to without ending up with nothing.
        var types: [NoteType] = []
        /// Tags on the notes shown, most used first.
        var tags: [String] = []
    }

    func results(in entries: [Entry]) -> Results {
        let words = words
        // Not in `searchText`: the user can rename their own types.
        let typeNames = Dictionary(uniqueKeysWithValues: Set(entries.map(\.note.type)).map { ($0, Self.normalized($0.title)) })
        let ofAnyType = entries.filter { entry in
            tags.isSubset(of: entry.note.tags) && words.allSatisfy { word in
                entry.searchText.contains(word) || typeNames[entry.note.type]?.contains(word) == true
            }
        }
        let notes = ofAnyType.map(\.note).filter { types.isEmpty || types.contains($0.type) }

        let presentTypes = Set(ofAnyType.map(\.note.type)).union(types)
        var tagCounts: [String: Int] = [:]
        for tag in notes.flatMap(\.tags) { tagCounts[tag, default: 0] += 1 }
        for tag in tags where tagCounts[tag] == nil { tagCounts[tag] = 0 }
        return Results(
            notes: notes,
            types: NoteType.ordered(present: presentTypes),
            tags: tagCounts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map(\.key)
        )
    }

    private var words: [String] {
        Self.normalized(query)
            .split(whereSeparator: \.isWhitespace)
            // Tags are shown with a #, so people type it too.
            .map { $0.hasPrefix("#") ? String($0.dropFirst()) : String($0) }
            .filter { !$0.isEmpty }
    }

    /// "Café" and "cafe" are the same word in a search.
    private static func normalized(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive, .widthInsensitive], locale: .current)
    }

    private static func text(of note: MockNote) -> String {
        var parts = [note.timelineTitle]
        if let message = note.timelineMessage { parts.append(message) }
        parts += note.tags
        if let details = note.details {
            parts += details.checklist?.map(\.text) ?? []
            parts += details.feelings ?? []
            if let author = details.author { parts.append(author) }
            if let summary = details.summary(for: note.type, title: note.timelineTitle) { parts.append(summary) }
        }
        parts += note.textBodyBlocks.compactMap { block in
            if case .media(let payload, _) = block.kind { return payload.caption }
            return nil
        }
        if let activity = note.workoutActivity { parts.append(activity) }
        for entry in note.workoutEntries {
            parts.append(entry.name)
            if let text = entry.note { parts.append(text) }
        }
        return parts.joined(separator: "\n")
    }
}
