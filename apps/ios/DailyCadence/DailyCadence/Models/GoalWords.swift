import Foundation

/// The lines about goals on Today and Progress. They come from
/// `goal-lines.json`, and the server can replace any of them without an app
/// update.
struct GoalWords: Codable, Equatable {
    var lines: [String: String]
    /// By ready-made goal, plus "own" for goals people write themselves.
    var goals: [String: [String: String]]

    static let bundled: GoalWords = {
        guard let url = Bundle.main.url(forResource: "goal-lines", withExtension: "json"), let data = try? Data(contentsOf: url),
              let words = try? JSONDecoder().decode(GoalWords.self, from: data) else {
            assertionFailure("goal-lines.json is missing or broken")
            return GoalWords(lines: [:], goals: [:])
        }
        return words
    }()

    static let maxLength = 120

    func line(_ key: String, _ values: [String: String] = [:]) -> String { Self.fill(lines[key] ?? "", values) }

    /// A goal's own wording, unless it's been renamed: "You read on 11 days"
    /// may not be true of a goal that's called something else by now.
    func goal(_ goal: Goal, _ key: String, _ values: [String: String] = [:]) -> String {
        let isReadyMade = GoalPreset.find(goal.preset)?.name == goal.name
        let text = (isReadyMade ? goal.preset.flatMap { goals[$0]?[key] } : nil) ?? goals["own"]?[key] ?? ""
        return Self.fill(text, values.merging(["name": goal.name]) { $1 })
    }

    /// Takes over what the server changed. A line that's empty, very long or
    /// asks for a value the app doesn't have keeps the app's own wording.
    func replacing(with other: GoalWords) -> GoalWords {
        func merge(_ mine: [String: String], _ theirs: [String: String]) -> [String: String] {
            mine.merging(theirs.filter { key, text in
                guard let own = mine[key] else { return false }
                let isBlank = text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                return !isBlank && text.count <= Self.maxLength && Self.blanks(text).isSubset(of: Self.blanks(own))
            }) { $1 }
        }
        return GoalWords(
            lines: merge(lines, other.lines),
            goals: goals.merging(goals.keys.compactMap { key in other.goals[key].map { (key, merge(goals[key] ?? [:], $0)) } }) { $1 }
        )
    }

    /// The names in braces. A brace left open counts as one of its own.
    static func blanks(_ text: String) -> Set<String> {
        Set(text.matches(of: /\{([a-z]*)\}?/).map { String($0.output.0) })
    }

    /// In one pass, so a goal called "{days}" stays as it's written.
    private static func fill(_ text: String, _ values: [String: String]) -> String {
        text.replacing(/\{([a-z]+)\}/) { values[String($0.output.1)] ?? "" }
    }
}
