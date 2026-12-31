import Foundation
import Testing
@testable import DailyCadence

struct RichTextTests {
    private let bold = RichText.Look(isBold: true)

    @Test func whatDoesNotFitIsRepaired() {
        let text = RichText("a\r\nb", lines: [.init(kind: .title), .init(), .init(kind: .check)], runs: [
            .init(start: 1, length: 1, look: bold), .init(start: 0, length: 1, look: bold), .init(start: 1, length: 99, look: .plain),
            .init(start: 2, length: 99, look: bold),
        ])
        #expect(text.text == "a\nb" && text.lines.count == 2)
        #expect(text.runs == [.init(start: 0, length: 3, look: bold)], "Touching runs that look the same are one")
        #expect(RichText("x", lines: [.init(kind: .body, indent: 9, isChecked: true)]).lines == [.init(indent: 4)])
    }

    @Test func piecesKeepTheirLinesAndLooks() {
        let text = RichText("Hi 👋\nyou", lines: [.init(kind: .heading), .init(kind: .bullet)], runs: [.init(start: 3, length: 5, look: bold)])
        #expect(text.rows.map(\.text.text) == ["Hi 👋", "you"])
        #expect(text.rows[1].text.runs == [.init(start: 0, length: 2, look: bold)])
        var joined = text.rows[0].text
        joined.append(text.rows[1].text)
        #expect(joined.text == text.text && joined.lines == text.lines)
        #expect(RichText("  a \n", runs: [.init(start: 2, length: 1, look: bold)]).trimmed == RichText("a", runs: [.init(start: 0, length: 1, look: bold)]))
    }

    @Test func numbersStartOverAfterOtherLines() {
        let n = RichText.Line(kind: .number), deep = RichText.Line(kind: .number, indent: 1)
        #expect(RichText.numbers(for: [n, deep, deep, n, deep, .init(), n]) == [1, 1, 2, 2, 1, nil, 1])
    }

    @Test func savesByMeaningAndReadsWhatEarlierVersionsSaved() throws {
        let text = RichText("a\nb", lines: [.init(), .init(kind: .check, isChecked: true)], runs: [.init(start: 0, length: 1, look: bold)])
        #expect(try JSONDecoder().decode(RichText.self, from: JSONEncoder().encode(text)) == text)
        let plain = try #require(String(data: JSONEncoder().encode(RichText("a")), encoding: .utf8))
        #expect(plain == #"{"text":"a"}"#)

        var old = AttributedString("Old ")
        old.append(AttributedString("draft", attributes: AttributeContainer().link(URL(string: "https://a.example")!)))
        #expect(try JSONDecoder().decode(RichText.self, from: JSONEncoder().encode(old)) == "Old draft")
        #expect(try JSONDecoder().decode([RichText].self, from: JSONEncoder().encode([AttributedString("x")])) == ["x"])

        let newer = #"{"text":"a\nb","rich":{"v":9,"lines":[{"i":0,"kind":"poem"},{"i":-4},{"i":1,"kind":"bullet"}],"runs":[]}}"#
        #expect(try JSONDecoder().decode(RichText.self, from: Data(newer.utf8)).lines.map(\.kind) == [.body, .bullet])
    }
}
