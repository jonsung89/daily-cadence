import SwiftUI

/// What a watch, ring or band recorded, on a card: heart rate, effort and a
/// small graph.
struct HealthSummaryView: View {
    let health: HealthSummary
    var showsLength = true
    var foreground: CardForeground = .standard

    @ScaledMetric(relativeTo: .footnote) private var graphHeight: CGFloat = 22

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            if let heart = health.heartRateLine {
                HStack(spacing: 8) {
                    Label(heart, systemImage: "heart.fill")
                        .labelStyle(TightLabelStyle())
                        .font(.DS.sans(size: 13, weight: .medium))
                        .foregroundStyle(foreground.primary)
                        .fixedSize(horizontal: false, vertical: true)
                    if let rates = health.heartRates {
                        HeartRateLine(rates: rates)
                            .stroke(foreground.secondary, style: StrokeStyle(lineWidth: 1.5, lineCap: .round, lineJoin: .round))
                            .frame(minWidth: 40, maxWidth: 120)
                            .frame(height: graphHeight)
                    }
                }
            }
            Text([health.effortLine(showsLength: showsLength), health.source].compactMap(\.self).joined(separator: " · "))
                .font(.DS.sans(size: 13, weight: .regular))
                .foregroundStyle(foreground.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(health.spoken(showsLength: showsLength))
    }
}

extension HealthSummary {
    func spoken(showsLength: Bool) -> String {
        var parts = ["Recorded by \(source)"]
        if let averageHeartRate { parts.append("average heart rate \(averageHeartRate)") }
        if let maxHeartRate { parts.append("highest \(maxHeartRate)") }
        if let effort = effortLine(showsLength: showsLength) {
            parts.append(effort.replacingOccurrences(of: " · ", with: ", ").replacingOccurrences(of: "kcal", with: "calories"))
        }
        return parts.joined(separator: ", ")
    }
}

/// Heart rate from start to end, scaled to its own lowest and highest.
nonisolated struct HeartRateLine: Shape {
    let rates: [Int]

    func path(in rect: CGRect) -> Path {
        guard rates.count > 1, let low = rates.min(), let high = rates.max() else { return Path() }
        // A steady heart rate stays a nearly flat line instead of a jagged one.
        let span = CGFloat(max(high - low, 20))
        return Path { path in
            path.addLines(rates.enumerated().map { index, rate in
                CGPoint(
                    x: rect.minX + rect.width * CGFloat(index) / CGFloat(rates.count - 1),
                    y: rect.maxY - rect.height * CGFloat(rate - low) / span
                )
            })
        }
    }
}

private struct TightLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            configuration.icon.imageScale(.small)
            configuration.title
        }
    }
}
