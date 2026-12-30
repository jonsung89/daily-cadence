import SwiftUI
import Charts

/// Progression view for one exercise (wireframe Screen 5): Swift Charts
/// line of the day's top set (or Epley est. 1RM), range filter, summary
/// stats, and a recent-days list. Data comes straight off the
/// `workout_sets` view via `ExerciseRepository.fetchHistory`; every
/// aggregation is `ExerciseProgressModel` (pure, unit-tested).
///
/// Presented as a sheet from the workout editor's entry menu; the
/// Dashboard (Block 5) pushes it with an `onSelectDay` callback so
/// recent rows can jump the timeline to that day.
struct ExerciseProgressScreen: View {
    let exerciseId: UUID
    let exerciseName: String
    /// When set, recent-day rows are tappable and hand the day back
    /// (Dashboard wires this to "switch to Today at that date").
    var onSelectDay: ((Date) -> Void)? = nil

    @State private var samples: [WorkoutSetSample] = []
    @State private var isLoading = true
    @State private var loadError: String? = nil
    @State private var metric: ExerciseProgressModel.Metric = .topSet
    @State private var range: ExerciseProgressModel.Range = .threeMonths
    /// Chart scrub selection (chartXSelection binds to a continuous
    /// date; we snap to the nearest day point for the tooltip).
    @State private var selectedDate: Date? = nil

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if isLoading {
                    loadingState
                } else if let loadError {
                    errorState(loadError)
                } else if samples.isEmpty {
                    emptyState
                } else {
                    content
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 24)
            .readableWidth()
        }
        .background(Color.DS.bg1)
        .navigationTitle(exerciseName)
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    private func load() async {
        guard let userId = AuthStore.shared.currentUserId else {
            loadError = "Not signed in."
            isLoading = false
            return
        }
        isLoading = true
        do {
            samples = try await ExerciseRepository.shared.fetchHistory(
                exerciseId: exerciseId,
                userId: userId
            )
            let available = ExerciseProgressModel.availableMetrics(samples)
            if !available.contains(metric), let first = available.first { metric = first }
            loadError = nil
        } catch {
            loadError = error.localizedDescription
        }
        isLoading = false
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        let metrics = ExerciseProgressModel.availableMetrics(samples)
        let windowed = ExerciseProgressModel.filter(samples, range: range)
        let points = ExerciseProgressModel.dayPoints(windowed, metric: metric)

        if metrics.count > 1 {
            metricPicker(metrics)
        }

        chart(points: points)

        rangePicker

        statsGrid

        recentList
    }

    private func metricPicker(_ metrics: [ExerciseProgressModel.Metric]) -> some View {
        Picker("Metric", selection: $metric) {
            ForEach(metrics) { Text($0.title).tag($0) }
        }
        .pickerStyle(.segmented)
    }

    private var rangePicker: some View {
        Picker("Range", selection: $range) {
            ForEach(ExerciseProgressModel.Range.allCases) { r in
                Text(r.rawValue).tag(r)
            }
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Chart

    @ViewBuilder
    private func chart(points: [ExerciseProgressModel.DayPoint]) -> some View {
        if points.isEmpty {
            VStack(spacing: 6) {
                Image(systemName: "chart.xyaxis.line")
                    .font(.system(size: 24, weight: .light))
                    .foregroundStyle(Color.DS.fg2)
                Text("No sets in this window")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 220)
            .background(chartSurface)
        } else {
            Chart {
                ForEach(points) { point in
                    LineMark(
                        x: .value("Day", point.day, unit: .day),
                        y: .value(metricAxisLabel, displayValue(point.value))
                    )
                    .foregroundStyle(Color.DS.sage)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .interpolationMethod(.monotone)

                    PointMark(
                        x: .value("Day", point.day, unit: .day),
                        y: .value(metricAxisLabel, displayValue(point.value))
                    )
                    .foregroundStyle(Color.DS.sageDeep)
                    .symbolSize(selectedPoint(in: points)?.day == point.day ? 90 : 36)
                }

                if let selected = selectedPoint(in: points) {
                    RuleMark(x: .value("Selected", selected.day, unit: .day))
                        .foregroundStyle(Color.DS.ink.opacity(0.25))
                        .lineStyle(StrokeStyle(lineWidth: 1, dash: [3, 3]))
                        .annotation(
                            position: .top,
                            spacing: 4,
                            overflowResolution: .init(x: .fit(to: .chart), y: .disabled)
                        ) {
                            selectionTooltip(selected)
                        }
                }
            }
            .chartXSelection(value: $selectedDate)
            .chartYScale(domain: yDomain(points: points))
            .chartYAxis {
                AxisMarks(position: .trailing) { value in
                    AxisGridLine().foregroundStyle(Color.DS.border1.opacity(0.6))
                    AxisValueLabel {
                        if let v = value.as(Double.self) {
                            Text(axisLabel(v))
                                .font(.DS.sans(size: 10, weight: .regular))
                                .foregroundStyle(Color.DS.fg2)
                        }
                    }
                }
            }
            .chartXAxis {
                AxisMarks(values: .automatic(desiredCount: 4)) { value in
                    AxisGridLine().foregroundStyle(Color.DS.border1.opacity(0.4))
                    AxisValueLabel {
                        if let d = value.as(Date.self) {
                            Text(d.formatted(.dateTime.month(.abbreviated).day()))
                                .font(.DS.sans(size: 10, weight: .regular))
                                .foregroundStyle(Color.DS.fg2)
                        }
                    }
                }
            }
            .frame(height: 220)
            .padding(14)
            .background(chartSurface)
        }
    }

    private var chartSurface: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.DS.bg2)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.DS.border1, lineWidth: 0.5)
            )
    }

    private func selectionTooltip(_ point: ExerciseProgressModel.DayPoint) -> some View {
        VStack(spacing: 2) {
            Text(valueLabel(point))
                .font(.DS.sans(size: 13, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
            Text(point.day.formatted(.dateTime.month(.abbreviated).day().year()))
                .font(.DS.sans(size: 11, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.DS.bg2)
                .shadow(color: .black.opacity(0.12), radius: 6, y: 2)
        )
    }

    /// Snaps the continuous chart selection to the nearest day point.
    private func selectedPoint(in points: [ExerciseProgressModel.DayPoint]) -> ExerciseProgressModel.DayPoint? {
        guard let selectedDate else { return nil }
        return points.min {
            abs($0.day.timeIntervalSince(selectedDate)) < abs($1.day.timeIntervalSince(selectedDate))
        }
    }

    /// Weight y-axis starts near the data floor, not zero — a 200→225 lb
    /// progression is the story; zero-basing flattens it to a hairline.
    /// (Standard in Strong/Hevy; distance keeps a zero floor.)
    private func yDomain(points: [ExerciseProgressModel.DayPoint]) -> ClosedRange<Double> {
        let values = points.map { displayValue($0.value) }
        guard let minV = values.min(), let maxV = values.max() else { return 0...1 }
        if metric != .topSet, metric != .estOneRepMax {
            return 0...(maxV * 1.15 + 0.1)
        }
        let pad = Swift.max((maxV - minV) * 0.15, 5)
        return Swift.max(0, minV - pad)...(maxV + pad)
    }

    // MARK: - Unit helpers

    private var weightUnit: WeightUnit { AppPreferencesStore.shared.weightUnit }
    private var usesMiles: Bool { Locale.current.measurementSystem == .us }

    private var metricAxisLabel: String {
        switch metric {
        case .topSet, .estOneRepMax:          return "Weight"
        case .distance, .duration, .mostReps: return metric.title
        }
    }

    private func displayValue(_ canonical: Double) -> Double {
        metric.displayValue(canonical, weightUnit: weightUnit, usesMiles: usesMiles)
    }

    private func axisLabel(_ displayed: Double) -> String {
        switch metric {
        case .topSet, .estOneRepMax, .mostReps:
            return "\(Int(displayed.rounded()))"
        case .distance, .duration:
            return displayed.formatted(.number.precision(.fractionLength(0...1)))
        }
    }

    private func valueLabel(_ point: ExerciseProgressModel.DayPoint) -> String {
        switch metric {
        case .topSet, .estOneRepMax:
            var label = weightUnit.formattedWithUnit(fromKg: point.value)
            if metric == .topSet, let reps = point.reps { label += " × \(reps)" }
            return label
        case .distance:
            let v = displayValue(point.value)
            return String(format: "%.1f %@", v, usesMiles ? "mi" : "km")
        case .duration:
            return displayValue(point.value).formatted(.number.precision(.fractionLength(0...1))) + " min"
        case .mostReps:
            return "\(Int(point.value)) reps"
        }
    }

    // MARK: - Stats

    @ViewBuilder
    private var statsGrid: some View {
        let stats = ExerciseProgressModel.stats(samples)
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible())], spacing: 10) {
            if let kg = stats.heaviestKg {
                statCard(
                    title: "Heaviest set",
                    value: weightUnit.formattedWithUnit(fromKg: kg)
                        + (stats.heaviestReps.map { " × \($0)" } ?? ""),
                    caption: stats.heaviestDay?.formatted(.dateTime.month(.abbreviated).day())
                )
            }
            if let est = stats.bestEstOneRepMaxKg {
                statCard(
                    title: "Best est. 1RM",
                    value: weightUnit.formattedWithUnit(fromKg: est),
                    caption: "Epley formula"
                )
            }
            if let lastKg = stats.lastTopSetKg {
                statCard(
                    title: "Last session",
                    value: weightUnit.formattedWithUnit(fromKg: lastKg)
                        + (stats.lastTopSetReps.map { " × \($0)" } ?? ""),
                    caption: stats.lastDay?.formatted(.dateTime.month(.abbreviated).day())
                )
            }
            statCard(
                title: "Days logged",
                value: "\(stats.daysLogged)",
                caption: nil
            )
        }
    }

    private func statCard(title: String, value: String, caption: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(title)
                .font(.DS.sans(size: 11, weight: .bold))
                .textCase(.uppercase)
                .tracking(1.0)
                .foregroundStyle(Color.DS.fg2)
            Text(value)
                .font(.DS.sans(size: 17, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            if let caption {
                Text(caption)
                    .font(.DS.sans(size: 11, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.DS.border1, lineWidth: 0.5)
        )
    }

    // MARK: - Recent list

    @ViewBuilder
    private var recentList: some View {
        let rows = ExerciseProgressModel.recentRows(samples)
        if !rows.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                SectionLabel("Recent")
                VStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.element.id) { index, row in
                        recentRow(row)
                        if index < rows.count - 1 {
                            Divider().background(Color.DS.border1.opacity(0.6))
                        }
                    }
                }
                .background(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.DS.bg2)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .stroke(Color.DS.border1, lineWidth: 0.5)
                )
            }
        }
    }

    private func recentRow(_ row: ExerciseProgressModel.RecentRow) -> some View {
        let detail: String = {
            if let kg = row.topSetKg {
                var text = weightUnit.formattedWithUnit(fromKg: kg)
                if let reps = row.topSetReps { text += " × \(reps)" }
                text += row.setCount == 1 ? " · 1 set" : " · \(row.setCount) sets"
                return text
            }
            var parts: [String] = []
            if row.totalDurationSeconds > 0 {
                parts.append("\(Int((Double(row.totalDurationSeconds) / 60).rounded())) min")
            }
            if parts.isEmpty, let reps = row.topSetReps {
                parts.append("\(reps) reps")
            }
            if row.totalDistanceMeters > 0 {
                let v = usesMiles ? row.totalDistanceMeters / 1609.344 : row.totalDistanceMeters / 1000
                parts.append(String(format: "%.1f %@", v, usesMiles ? "mi" : "km"))
            }
            if parts.isEmpty {
                parts.append(row.setCount == 1 ? "1 set" : "\(row.setCount) sets")
            }
            return parts.joined(separator: " · ")
        }()

        return Button {
            onSelectDay?(row.day)
        } label: {
            HStack {
                Text(row.day.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                    .font(.DS.sans(size: 14, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 8)
                Text(detail)
                    .font(.DS.sans(size: 13, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
                if onSelectDay != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Color.DS.ink.opacity(0.3))
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(onSelectDay == nil)
    }

    // MARK: - States

    private var loadingState: some View {
        HStack(spacing: 10) {
            ProgressView().tint(Color.DS.sage)
            Text("Loading history…")
                .font(.DS.sans(size: 14, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
    }

    private func errorState(_ message: String) -> some View {
        VStack(spacing: 8) {
            Text("Couldn't load this exercise's history.")
                .font(.DS.sans(size: 14, weight: .medium))
                .foregroundStyle(Color.DS.ink)
            Text(message)
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
                .multilineTextAlignment(.center)
            Button("Retry") {
                Task { await load() }
            }
            .font(.DS.sans(size: 14, weight: .semibold))
            .foregroundStyle(Color.DS.sageDeep)
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 48)
        .padding(.horizontal, 24)
    }

    private var emptyState: some View {
        VStack(spacing: 8) {
            Image(systemName: "chart.xyaxis.line")
                .font(.system(size: 30, weight: .light))
                .foregroundStyle(Color.DS.ink.opacity(0.3))
            Text("No logs yet")
                .font(.DS.sans(size: 15, weight: .medium))
                .foregroundStyle(Color.DS.ink.opacity(0.7))
            Text("Log \(exerciseName) in a workout and your progression shows up here.")
                .font(.DS.sans(size: 13, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 60)
        .padding(.horizontal, 24)
    }
}

#Preview {
    NavigationStack {
        ExerciseProgressScreen(exerciseId: UUID(), exerciseName: "Back Squat")
    }
}
