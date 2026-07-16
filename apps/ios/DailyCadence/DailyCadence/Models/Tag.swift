import Foundation

/// Tag normalization, validation, and the curated starter set.
///
/// Tags are stored as `[String]` on `MockNote.tags`, mirroring the
/// `notes.tags text[]` column. All values flowing into that array
/// must pass through `Tag.normalize` first so stored tags are
/// canonical (`"dental"`, never `"Dental"` or `" dental "`).
///
/// Spec: §5 (Tags) — model, normalization rules, starter set.
enum Tag {
    /// Per-tag character cap. The schema's CHECK constraint enforces
    /// `cardinality(tags) <= 8` at the database level; the
    /// per-element shape (length / charset) lives client-side because
    /// CHECK constraints can't run subqueries on array elements.
    static let maxLength = 32

    /// Per-note tag-count cap. Mirrors the database `notes_tags_shape`
    /// CHECK constraint.
    static let maxPerNote = 8

    /// Normalizes raw user input into a canonical tag, or returns `nil`
    /// if the input can't be coerced into one.
    ///
    /// Rules per spec §5.5:
    /// - Lowercased.
    /// - Outer whitespace stripped.
    /// - Internal whitespace runs collapse to a single hyphen
    ///   (`"Dental Cleaning"` → `"dental-cleaning"`).
    /// - Allowed chars: a–z, 0–9, hyphen.
    /// - Leading / trailing hyphens stripped after normalization.
    /// - Empty result → `nil`.
    /// - Result longer than `maxLength` → `nil`.
    static func normalize(_ input: String) -> String? {
        let lowered = input.lowercased()
        let trimmed = lowered.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // Collapse whitespace runs into single hyphens.
        var collapsed = ""
        var lastWasSpace = false
        for char in trimmed {
            if char.isWhitespace {
                if !lastWasSpace {
                    collapsed.append("-")
                    lastWasSpace = true
                }
            } else {
                collapsed.append(char)
                lastWasSpace = false
            }
        }

        // Strip leading / trailing hyphens (a stray "-foo-" can result
        // from edge-whitespace inputs the collapse already handled).
        while collapsed.hasPrefix("-") { collapsed.removeFirst() }
        while collapsed.hasSuffix("-") { collapsed.removeLast() }
        guard !collapsed.isEmpty else { return nil }

        // Charset whitelist: lowercase letters, digits, hyphen.
        let valid = collapsed.allSatisfy {
            $0.isLowercase || $0.isNumber || $0 == "-"
        }
        guard valid else { return nil }
        guard collapsed.count <= maxLength else { return nil }

        return collapsed
    }

    /// Display-form of a stored canonical tag — capitalizes the leading
    /// letter for chip rendering. Hyphens stay (they're the canonical
    /// internal separator), so `pets-vet` displays as `Pets-vet`.
    static func display(_ tag: String) -> String {
        guard let first = tag.first else { return tag }
        return first.uppercased() + tag.dropFirst()
    }
}

/// Curated starter set of life-admin tags. Always available in the
/// suggestion picker, ranked last; only surfaces once typed-matched
/// or used at least once, so a fresh user doesn't see an imposed
/// taxonomy.
///
/// Lives in code (not the database) because it's a UX seed rather
/// than a data fixture; clients can ship updated lists without a
/// migration.
///
/// Spec: §5.2.
enum TagCatalog {
    static let builtIn: [String] = [
        "dental",
        "medical",
        "vision",
        "car",
        "home",
        "bills",
        "subscription",
        "travel",
        "work",
        "tax",
        "gift",
        "pets-vet",
        "kids",
    ]
}
