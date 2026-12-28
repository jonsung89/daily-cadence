import SwiftUI

/// Every past workout that can be done again, newest first.
struct RepeatWorkoutSheet: View {
    let workouts: [MockNote]
    let onPick: (MockNote) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var matches: [MockNote] {
        let words = query.split(separator: " ")
        return workouts.filter { workout in
            let text = ([workout.timelineTitle, workout.workoutActivity ?? ""] + workout.workoutEntries.map(\.name)).joined(separator: " ")
            return words.allSatisfy { text.localizedStandardContains($0) }
        }
    }

    var body: some View {
        NavigationStack {
            List(matches) { workout in
                PastWorkoutRow(workout: workout) {
                    onPick(workout)
                    dismiss()
                }
                .listRowBackground(Color.DS.bg2)
                .listRowInsets(EdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16))
            }
            .scrollContentBackground(.hidden)
            .background(Color.DS.bg1)
            .overlay {
                if matches.isEmpty { ContentUnavailableView.search(text: query) }
            }
            .navigationTitle("Repeat a past workout")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search workouts or exercises")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }
}

/// A past workout: its name, when it was, and what was in it.
struct PastWorkoutRow: View {
    let workout: MockNote
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(workout.timelineTitle)
                            .font(.DS.sans(size: 15, weight: .medium))
                            .foregroundStyle(Color.DS.ink)
                        if let date = workout.occurredAt {
                            Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                                .font(.DS.sans(size: 12, weight: .regular))
                                .foregroundStyle(Color.DS.ink.opacity(0.6))
                        }
                    }
                    Text(workout.workoutContents)
                        .font(.DS.sans(size: 12, weight: .regular))
                        .foregroundStyle(Color.DS.ink.opacity(0.6))
                        .lineLimit(2)
                }
                Spacer(minLength: 0)
                Image(systemName: "arrow.clockwise")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Color.DS.sageDeep)
                    .accessibilityHidden(true)
            }
            .padding(.vertical, 8)
            .frame(minHeight: 52)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Adds this to your workout")
    }
}

/// The same past workout as a card to swipe through.
struct PastWorkoutCard: View {
    let workout: MockNote
    let action: () -> Void

    @ScaledMetric private var width = 150

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text(workout.timelineTitle)
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                    .lineLimit(2)
                if let date = workout.occurredAt {
                    Text(date.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()))
                        .font(.DS.sans(size: 12, weight: .regular))
                        .foregroundStyle(Color.DS.ink.opacity(0.6))
                }
                Text(workout.workoutContents)
                    .font(.DS.sans(size: 13, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.8))
                    .lineLimit(2)
                    .padding(.top, 5)
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(width: min(width, 260), alignment: .topLeading)
            .frame(minHeight: 104, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.DS.bg2.opacity(0.7))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Adds this to your workout")
    }
}

extension MockNote {
    /// What was in a workout: its exercises, and the class unless that's
    /// already the title. A class on its own says how long it was.
    var workoutContents: String {
        var parts = workoutEntries.map(\.name)
        if let workoutActivity, workoutActivity != timelineTitle { parts.insert(workoutActivity, at: 0) }
        if parts.isEmpty, let seconds = workoutDurationSeconds { return WorkoutTime.length(seconds) }
        return parts.isEmpty ? "Class" : parts.joined(separator: ", ")
    }
}

extension WorkoutHistory.Session {
    /// "Last: Jul 12 · 225 lb × 5"
    var caption: String {
        ExerciseLastLogged(date: date, weightKg: topSet?.weightKg, reps: topSet?.reps).caption
    }
}

extension ExerciseLastLogged {
    var caption: String {
        var parts = ["Last: \(date.formatted(.dateTime.month(.abbreviated).day()))"]
        if let weightKg {
            let weight = AppPreferencesStore.shared.weightUnit.formattedWithUnit(fromKg: weightKg)
            parts.append(reps.map { "\(weight) × \($0)" } ?? weight)
        } else if let reps {
            parts.append(reps == 1 ? "1 rep" : "\(reps) reps")
        }
        return parts.joined(separator: " · ")
    }
}
