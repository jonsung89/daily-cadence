import Foundation

/// What a watch, ring or band recorded during a workout. Saved with the note,
/// so it shows on every device and stays after Health data is deleted.
struct HealthSummary: Codable, Hashable {
    /// The Apple Health session this came from.
    var sessionId: String
    /// "Apple Watch", "WHOOP", or "Apple Watch, WHOOP" when both recorded it.
    var source: String
    var minutes: Int?
    var kcal: Int?
    var distanceMeters: Double?
    var averageHeartRate: Int?
    var maxHeartRate: Int?
    /// Beats per minute at even steps from start to end, for the small graph.
    var heartRates: [Int]?

    /// How much of it is filled in. A watch often sends the workout first and
    /// its heart rate a little later.
    var completeness: Int {
        [minutes != nil, kcal != nil, distanceMeters != nil, averageHeartRate != nil,
         maxHeartRate != nil, heartRates != nil].filter(\.self).count
    }

    /// "32 min · 3.2 mi · 335 kcal". The length is left out where the workout
    /// already shows its own.
    func effortLine(showsLength: Bool, usesMiles: Bool = Locale.current.measurementSystem == .us) -> String? {
        var parts: [String] = []
        if showsLength, let minutes, minutes > 0 { parts.append("\(minutes) min") }
        if let distanceMeters, distanceMeters > 100 {
            parts.append(String(format: "%.1f %@", distanceMeters / (usesMiles ? 1609.344 : 1000), usesMiles ? "mi" : "km"))
        }
        if let kcal, kcal > 0 { parts.append("\(kcal) kcal") }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// "132 avg · 168 max"
    var heartRateLine: String? {
        guard let averageHeartRate else { return nil }
        return "\(averageHeartRate) avg" + (maxHeartRate.map { " · \($0) max" } ?? "")
    }
}
