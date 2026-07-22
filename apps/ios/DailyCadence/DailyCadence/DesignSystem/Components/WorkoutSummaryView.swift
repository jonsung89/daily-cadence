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

    var body: some View {
        let unit = AppPreferencesStore.shared.weightUnit
        VStack(alignment: .leading, spacing: 4) {
            ForEach(entries.prefix(maxRows)) { entry in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Circle()
                        .fill(accentColor)
                        .frame(width: 4, height: 4)
                        .alignmentGuide(.firstTextBaseline) { d in d[VerticalAlignment.center] + 4 }
                    Text(entry.name)
                        .font(.DS.sans(size: 13, weight: .medium))
                        .foregroundStyle(Color.DS.ink.opacity(0.85))
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Text(detail(for: entry, unit: unit))
                        .font(.DS.sans(size: 12, weight: .regular))
                        .foregroundStyle(Color.DS.fg2)
                        .lineLimit(1)
                }
            }
            if entries.count > maxRows {
                Text("+\(entries.count - maxRows) more")
                    .font(.DS.sans(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
                    .padding(.leading, 10)
            }
            Text(entries.summaryLine(unit: unit))
                .font(.DS.sans(size: 11, weight: .regular))
                .foregroundStyle(Color.DS.fg2.opacity(0.8))
                .padding(.top, 2)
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
