import SwiftUI

/// Compact exercise-log summary rendered inside note cards (Timeline
/// `NoteCard` + Board `KeepCard`) when a note carries `workoutEntries`.
///
/// One row per exercise — name left, top set / cardio totals right —
/// capped at `maxRows` with a "+N more" spill line, then a footer with
/// the whole-workout aggregate ("3 exercises · 9 sets · 12,450 lb").
/// Weight displays in the user's `AppPreferencesStore.weightUnit`;
/// reading it inside `body` makes every card re-render on a unit switch.
struct WorkoutSummaryView: View {
    let entries: [WorkoutEntry]
    /// Bullet color — the note type's pigment (terracotta for workout).
    let accentColor: Color
    /// Row cap before spilling to "+N more". Board cards pass a lower
    /// cap than the single-column timeline.
    var maxRows: Int = 4
    /// Foreground palette from the host card (dynamic-contrast aware).
    var foreground: CardForeground = .standard
    /// Session length, appended to the aggregate line when tracked.
    var durationSeconds: Int? = nil
    /// The class, unless the card's title already says it.
    var activity: String? = nil
    var effort: WorkoutEffort? = nil

    var body: some View {
        let unit = AppPreferencesStore.shared.weightUnit
        VStack(alignment: .leading, spacing: 5) {
            ForEach(entries.prefix(maxRows)) { entry in
                entryRow(entry, unit: unit)
            }
            if entries.count > maxRows {
                Text("+\(entries.count - maxRows) more")
                    .font(.DS.sans(size: 13, weight: .regular))
                    .foregroundStyle(foreground.tertiary)
                    .padding(.leading, 10)
            }
            if !aggregateLine.isEmpty {
                Text(aggregateLine)
                    .font(.DS.sans(size: 13, weight: .regular))
                    .foregroundStyle(foreground.tertiary)
                    .padding(.top, 2)
            }
        }
    }

    /// "7 exercises · 22 sets · 1h 8m", or "Hot yoga · 1h · Medium effort".
    private var aggregateLine: String {
        var parts: [String] = []
        if let activity { parts.append(activity) }
        if !entries.isEmpty { parts.append(entries.summaryLine) }
        if let durationSeconds, durationSeconds > 0 {
            parts.append(WorkoutDuration.formatted(seconds: durationSeconds))
        }
        if let effort { parts.append("\(effort.title) effort") }
        return parts.joined(separator: " · ")
    }

    /// One exercise line. `ViewThatFits` keeps name + numbers on a
    /// single line when the card is wide enough (Timeline) and stacks
    /// them — fully wrapped, never truncated — on narrow Board cells.
    /// Ink-based colors throughout: the warm-gray `fg2` disappears
    /// against saturated type tints (same lesson as E.5.22b body text).
    private func entryRow(_ entry: WorkoutEntry, unit: WeightUnit) -> some View {
        let name = Text(entry.name)
            .font(.DS.sans(size: 14, weight: .medium))
            .foregroundStyle(foreground.primary)
        let detailText = Text(detail(for: entry, unit: unit))
            .font(.DS.sans(size: 13, weight: .regular))
            .foregroundStyle(foreground.secondary)
        return HStack(alignment: .top, spacing: 6) {
            Circle()
                .fill(accentColor)
                .frame(width: 4, height: 4)
                .padding(.top, 6)
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    name.lineLimit(1)
                    Spacer(minLength: 6)
                    detailText.lineLimit(1)
                }
                VStack(alignment: .leading, spacing: 1) {
                    name.fixedSize(horizontal: false, vertical: true)
                    detailText.fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    /// Right-column detail: strength → "225 lb × 5 · 3 sets";
    /// cardio → "30 min · 3.1 mi"; plan-only → "no sets".
    private func detail(for entry: WorkoutEntry, unit: WeightUnit) -> String {
        let liveSets = entry.sets.filter { !$0.isEmpty }
        if let top = entry.topSet, let kg = top.weightKg {
            var text = unit.formattedWithUnit(fromKg: kg)
            if let reps = top.reps { text += " × \(reps)" }
            if liveSets.count > 1 { text += " · \(liveSets.count) sets" }
            return text
        }
        if entry.totalDurationSeconds > 0 || entry.totalDistanceMeters > 0 {
            var parts: [String] = []
            if entry.totalDurationSeconds > 0 {
                parts.append("\(Int((Double(entry.totalDurationSeconds) / 60.0).rounded())) min")
            }
            if entry.totalDistanceMeters > 0 {
                let usesMiles = Locale.current.measurementSystem == .us
                let value = usesMiles
                    ? entry.totalDistanceMeters / 1609.344
                    : entry.totalDistanceMeters / 1000.0
                let rounded = (value * 10).rounded() / 10
                let formatted = rounded == rounded.rounded()
                    ? String(Int(rounded.rounded()))
                    : String(format: "%.1f", rounded)
                parts.append("\(formatted) \(usesMiles ? "mi" : "km")")
            }
            return parts.joined(separator: " · ")
        }
        if liveSets.isEmpty { return "no sets" }
        if let reps = liveSets.first?.reps {
            return liveSets.count > 1 ? "\(liveSets.count) × \(reps) reps" : "\(reps) reps"
        }
        return liveSets.count == 1 ? "1 set" : "\(liveSets.count) sets"
    }
}

#Preview {
    VStack(alignment: .leading, spacing: 16) {
        WorkoutSummaryView(
            entries: [
                WorkoutEntry(name: "Back Squat", sets: [
                    WorkoutSet(reps: 5, weightKg: 102.5),
                    WorkoutSet(reps: 5, weightKg: 102.5),
                    WorkoutSet(reps: 3, weightKg: 107.0),
                ]),
                WorkoutEntry(name: "Romanian Deadlift", sets: [
                    WorkoutSet(reps: 8, weightKg: 84.0),
                    WorkoutSet(reps: 8, weightKg: 84.0),
                ]),
                WorkoutEntry(name: "Treadmill Run", sets: [
                    WorkoutSet(durationSeconds: 1800, distanceMeters: 5000),
                ]),
                WorkoutEntry(name: "Plank", sets: [WorkoutSet(reps: 3)]),
                WorkoutEntry(name: "Face Pulls", sets: [WorkoutSet(reps: 15, weightKg: 25)]),
            ],
            accentColor: .DS.workout
        )
    }
    .padding(20)
    .background(Color.DS.bg2)
}

/// Provenance chip for auto-imported Apple Health sessions — tells the
/// user the card wasn't hand-written and can simply be deleted if
/// unwanted (a deleted import never re-imports).
struct HealthImportChip: View {
    var foreground: CardForeground = .standard

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "heart.fill")
                .font(.system(size: 9, weight: .semibold))
            Text("Apple Health")
                .font(.DS.sans(size: 11, weight: .semibold))
        }
        .foregroundStyle(foreground.tertiary)
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Capsule().fill(foreground.tertiary.opacity(0.12)))
        .accessibilityLabel("Auto-imported from Apple Health")
    }
}
