import Foundation
import Testing
@testable import DailyCadence

/// Normalization + display coverage for `Tag`. The schema's per-element
/// shape rules (charset, length) live entirely client-side because
/// Postgres CHECK constraints can't iterate array elements — these
/// tests are the only line of defense.
struct TagTests {

    @Test func lowercasesInput() {
        #expect(Tag.normalize("Dental") == "dental")
        #expect(Tag.normalize("DENTAL") == "dental")
    }

    @Test func trimsLeadingAndTrailingWhitespace() {
        #expect(Tag.normalize("  dental  ") == "dental")
    }

    @Test func collapsesInternalSpacesToHyphens() {
        #expect(Tag.normalize("Dental Cleaning") == "dental-cleaning")
        // Multiple spaces in a row collapse to a single hyphen.
        #expect(Tag.normalize("Dental   Cleaning") == "dental-cleaning")
    }

    @Test func stripsLeadingAndTrailingHyphens() {
        // Edge whitespace becomes a hyphen via the collapse step; we
        // strip it after so users don't end up with `-foo-`-shaped tags.
        #expect(Tag.normalize("-dental-") == "dental")
    }

    @Test func acceptsLettersDigitsAndHyphens() {
        #expect(Tag.normalize("tax-2026") == "tax-2026")
        #expect(Tag.normalize("pets-vet") == "pets-vet")
    }

    @Test func rejectsInvalidCharacters() {
        #expect(Tag.normalize("Dental!") == nil)
        #expect(Tag.normalize("hello@world") == nil)
        #expect(Tag.normalize("dollar$") == nil)
    }

    @Test func rejectsEmptyAndWhitespaceOnly() {
        #expect(Tag.normalize("") == nil)
        #expect(Tag.normalize("   ") == nil)
        #expect(Tag.normalize("---") == nil)  // strips to empty
    }

    @Test func rejectsTooLong() {
        let long = String(repeating: "a", count: Tag.maxLength + 1)
        #expect(Tag.normalize(long) == nil)
        // At-limit input (32 chars) is still accepted.
        let atLimit = String(repeating: "a", count: Tag.maxLength)
        #expect(Tag.normalize(atLimit) == atLimit)
    }

    @Test func displayCapitalizesLeadingLetter() {
        #expect(Tag.display("dental") == "Dental")
        #expect(Tag.display("pets-vet") == "Pets-vet")
        #expect(Tag.display("") == "")
    }
}
