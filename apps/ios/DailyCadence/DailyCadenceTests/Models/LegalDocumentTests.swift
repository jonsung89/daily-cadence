import Foundation
import Testing
@testable import DailyCadence

struct LegalDocumentTests {
    @Test(arguments: LegalDocument.Kind.allCases)
    func loadsWithContent(_ kind: LegalDocument.Kind) throws {
        let document = try #require(LegalLibrary.load()?.document(kind))
        #expect(document.title == kind.title)
        #expect(!document.intro.isEmpty)
        #expect(document.sections.count >= 5)
        for section in document.sections {
            #expect(!section.heading.isEmpty)
            let texts = (section.paragraphs ?? []) + (section.points ?? []) + [section.closing].compactMap(\.self)
            #expect(!texts.isEmpty, "\(section.heading) has no text")
            #expect(texts.allSatisfy { !$0.isEmpty })
        }
        // The screen tells sections apart by their headings.
        #expect(Set(document.sections.map(\.heading)).count == document.sections.count)
    }

    @Test func updatedDayIsTheDayInTheFile() throws {
        let library = try #require(LegalLibrary.load())
        let day = try #require(library.updatedDay)
        let parts = Calendar(identifier: .gregorian).dateComponents([.year, .month, .day], from: day)
        #expect(String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0) == library.updated)
    }
}
