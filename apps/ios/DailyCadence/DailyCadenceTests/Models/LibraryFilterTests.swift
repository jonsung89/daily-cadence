import Foundation
import Testing
@testable import DailyCadence

@MainActor
struct LibraryFilterTests {
    private func note(
        _ title: String, _ type: NoteType = .general, tags: [String] = [], body: String? = nil,
        exercises: [String] = [], on date: Date = .now
    ) -> MockNote {
        MockNote(
            occurredAt: date, type: type, content: .text(title: title, message: body.map(AttributedString.init)),
            tags: tags, workoutEntries: exercises.map { WorkoutEntry(exerciseId: UUID(), name: $0) }
        )
    }

    private var entries: [LibraryFilter.Entry] {
        [
            note("Kimchi jjigae", .recipe, tags: ["korean", "spicy"], body: "Pork belly and tofu"),
            note("Japchae", .recipe, tags: ["korean"]),
            note("Café with Sam", .general, tags: ["weekend"]),
            note("Leg day", .workout, exercises: ["Back Squat"]),
        ].map(LibraryFilter.Entry.init)
    }

    private func titles(_ filter: LibraryFilter) -> [String] {
        filter.results(in: entries).notes.map(\.timelineTitle)
    }

    @Test func everyWordHasToMatchSomewhere() {
        #expect(titles(LibraryFilter(query: "korean")) == ["Kimchi jjigae", "Japchae"])
        #expect(titles(LibraryFilter(query: "KOREAN tofu ")) == ["Kimchi jjigae"], "One in a tag, one in the text")
        #expect(titles(LibraryFilter(query: "#spicy")) == ["Kimchi jjigae"])
        #expect(titles(LibraryFilter(query: "cafe")) == ["Café with Sam"])
        #expect(titles(LibraryFilter(query: "squat")) == ["Leg day"])
        #expect(titles(LibraryFilter(query: "recipe")).count == 2, "The type's name counts")
        #expect(titles(LibraryFilter(query: "  ")).count == 4)
        #expect(titles(LibraryFilter(query: "sushi")).isEmpty)
    }

    @Test func typesWidenAndTagsNarrow() {
        #expect(titles(LibraryFilter(types: [.recipe, .workout])).count == 3)
        #expect(titles(LibraryFilter(query: "korean", tags: ["spicy"])) == ["Kimchi jjigae"])
        #expect(titles(LibraryFilter(tags: ["korean", "weekend"])).isEmpty)
    }

    @Test func offersOnlyFiltersThatLeadSomewhere() {
        let korean = LibraryFilter(query: "korean").results(in: entries)
        #expect(korean.types == [.recipe])
        #expect(korean.tags == ["korean", "spicy"], "Most used first")

        let workouts = LibraryFilter(types: [.workout]).results(in: entries)
        #expect(workouts.types.contains(.recipe), "Another type can still be added")
        #expect(workouts.tags.isEmpty)

        let stuck = LibraryFilter(query: "sushi", types: [.recipe], tags: ["spicy"]).results(in: entries)
        #expect(stuck.types == [.recipe] && stuck.tags == ["spicy"], "A chosen filter stays, so it can be turned off")
    }

    @Test func rowsAreMonthsInBatches() {
        let calendar = Calendar.current
        let december = calendar.date(from: DateComponents(year: 2026, month: 12, day: 25))!
        let november = calendar.date(from: DateComponents(year: 2026, month: 11, day: 30))!
        let notes = (0..<5).map { _ in note("D", on: december) } + [note("N", on: november)]
        let counts = LibraryRow.rows(for: notes, batch: 2).map { row in
            switch row.kind {
            case .month(_, let count): return "month \(count)"
            case .notes(let notes): return "\(notes.count)"
            }
        }
        #expect(counts == ["month 5", "2", "2", "1", "month 1", "1"])
        #expect(LibraryRow.rows(for: []).isEmpty)
    }
}
