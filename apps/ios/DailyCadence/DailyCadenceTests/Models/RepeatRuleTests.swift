import Foundation
import Testing
@testable import DailyCadence

/// Round-trip + display-label coverage for `RepeatRule`. The model
/// mirrors the `notes.repeat_rule jsonb` column; encode/decode
/// fidelity matters because anything we write needs to come back the
/// same shape on the next fetch (or a recurring milestone's "Year N"
/// counter would drift across saves).
struct RepeatRuleTests {

    private let encoder: JSONEncoder = {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return e
    }()
    private let decoder = JSONDecoder()

    @Test func yearlyRoundTrips() throws {
        let original = RepeatRule(kind: .yearly)
        let data = try encoder.encode(original)
        let decoded = try decoder.decode(RepeatRule.self, from: data)
        #expect(decoded == original)
    }

    @Test func intervalDaysSerializesAsSnakeCaseKind() throws {
        // The schema vocabulary uses `interval_days`, not `intervalDays`
        // — Swift case → JSON value mapping must respect that.
        let rule = RepeatRule(kind: .intervalDays, interval: 90)
        let data = try encoder.encode(rule)
        let json = String(data: data, encoding: .utf8) ?? ""
        #expect(json.contains("\"kind\":\"interval_days\""))
        #expect(json.contains("\"interval\":90"))
    }

    @Test func decodeWithoutIntervalDefaultsToOne() throws {
        // A row written before this column added defaults, or a manual
        // SQL insert without `interval`, should still decode cleanly.
        let json = #"{ "kind": "weekly", "anchor": "due" }"#.data(using: .utf8)!
        let decoded = try decoder.decode(RepeatRule.self, from: json)
        #expect(decoded.kind == .weekly)
        #expect(decoded.interval == 1)
        #expect(decoded.anchor == .due)
    }

    @Test func decodeWithoutAnchorDefaultsToDue() throws {
        let json = #"{ "kind": "monthly", "interval": 1 }"#.data(using: .utf8)!
        let decoded = try decoder.decode(RepeatRule.self, from: json)
        #expect(decoded.anchor == .due)
    }

    @Test func displayLabelsForFixedCadences() {
        #expect(RepeatRule(kind: .daily).displayLabel == "Daily")
        #expect(RepeatRule(kind: .weekly).displayLabel == "Weekly")
        #expect(RepeatRule(kind: .monthly).displayLabel == "Monthly")
        #expect(RepeatRule(kind: .yearly).displayLabel == "Yearly")
    }

    @Test func displayLabelForCustomIntervalUsesCount() {
        #expect(RepeatRule(kind: .intervalDays, interval: 90).displayLabel == "Every 90 days")
        // Plural-aware copy for non-unit intervals on the fixed cadences too.
        #expect(RepeatRule(kind: .weekly, interval: 2).displayLabel == "Every 2 weeks")
    }

    @Test func pickerCadencesContainAllFourFixedKinds() {
        let kinds = Set(RepeatRule.pickerCadences.map(\.kind))
        #expect(kinds == [.daily, .weekly, .monthly, .yearly])
    }
}
