import SwiftUI

/// Inline "Exercises" section of the note editor, shown for workout-type
/// notes (Beyond-MVP block; wireframe Screens 3a/3b modernized).
///
/// **Why inline, not a sub-screen:** the wireframe's Screen 3b (a separate
/// sets form per exercise) predates the pattern every current logger
/// (Strong, Hevy, Apple Fitness+) converged on — sets edit in place in the
/// workout body, one row per set, "+ Add set" repeats the last set. Inline
/// keeps the free-text body, photos, and the structured log on one canvas,
/// which is exactly DailyCadence's "workout is still a journal note" model.
///
/// Structure:
/// - one `entryCard` per `WorkoutEntry` (header + set rows + add-set)
/// - "+ Add exercise" → `ExercisePickerSheet` (Screen 3a)
/// - lb/kg toggle persists app-wide via `AppPreferencesStore.weightUnit`
struct WorkoutLogSection: View {
    @Bindable var draft: NoteDraftStore

    /// Per-entry input-mode override (weights vs time/distance). Defaults
    /// derive from the entry's sets + catalog muscle groups; the entry
    /// menu lets the user flip modes for mixed cases (weighted carries,
    /// timed planks). View-local — the saved shape is just whichever
    /// fields hold values.
    @State private var cardioOverrides: [UUID: Bool] = [:]

    @State private var isPickerPresented = false

    /// Entry ids whose optional note field is expanded. Auto-seeded for
    /// entries that already carry a note (edit mode).
    @State private var noteFieldEntryIds: Set<UUID> = []

    /// Non-nil presents `ExerciseProgressScreen` for that catalog
    /// exercise (entry menu → View progress).
    @State private var progressTarget: ProgressTarget? = nil

    /// Custom duration sheet (hours + minutes wheels).
    @State private var isDurationSheetPresented = false

    struct ProgressTarget: Identifiable {
        let id: UUID       // exercise id
        let name: String
    }

    var body: some View {
        let unit = AppPreferencesStore.shared.weightUnit
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel("Exercises")
                Spacer()
                if !draft.workoutEntries.isEmpty {
                    unitToggle(current: unit)
                }
            }

            ForEach(draft.workoutEntries) { entry in
                entryCard(entry, unit: unit)
            }

            if !draft.workoutEntries.isEmpty {
                Text(draft.workoutEntries.summaryLine)
                    .font(.DS.sans(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.55))
                    .padding(.leading, 2)
            }

            durationRow

            addExerciseButton
        }
        .padding(.top, 4)
        .sheet(isPresented: $isPickerPresented) {
            ExercisePickerSheet { picked in
                for exercise in picked {
                    draft.addWorkoutEntry(exercise: exercise)
                }
            }
        }
        .sheet(item: $progressTarget) { target in
            NavigationStack {
                ExerciseProgressScreen(exerciseId: target.id, exerciseName: target.name)
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { progressTarget = nil }
                                .fontWeight(.semibold)
                                .tint(Color.DS.sageDeep)
                        }
                    }
            }
            .presentationDragIndicator(.visible)
        }
        .onAppear {
            // Edit mode: entries loaded from a saved note keep their note
            // fields visible.
            for entry in draft.workoutEntries where entry.note != nil {
                noteFieldEntryIds.insert(entry.id)
            }
        }
    }

    // MARK: - Unit toggle

    private func unitToggle(current: WeightUnit) -> some View {
        Menu {
            Picker("Weight unit", selection: Binding(
                get: { AppPreferencesStore.shared.weightUnit },
                set: { AppPreferencesStore.shared.weightUnit = $0 }
            )) {
                ForEach(WeightUnit.allCases) { unit in
                    Text(unit == .pounds ? "Pounds (lb)" : "Kilograms (kg)").tag(unit)
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(current.rawValue)
                    .font(.DS.sans(size: 12, weight: .semibold))
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 8, weight: .semibold))
            }
            .foregroundStyle(Color.DS.ink.opacity(0.6))
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Capsule().fill(Color.DS.bg2))
            .overlay(Capsule().stroke(Color.DS.border1, lineWidth: 0.5))
        }
        .accessibilityLabel("Weight unit: \(current == .pounds ? "pounds" : "kilograms")")
    }

    // MARK: - Entry card

    private func entryCard(_ entry: WorkoutEntry, unit: WeightUnit) -> some View {
        let isCardio = effectiveCardio(entry)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                    if let caption = lastLoggedCaption(for: entry, unit: unit) {
                        Text(caption)
                            .font(.DS.sans(size: 11, weight: .regular))
                            .foregroundStyle(Color.DS.ink.opacity(0.5))
                    }
                }
                Spacer(minLength: 8)
                entryMenu(entry, isCardio: isCardio)
            }

            // Rows are 44pt tall so their controls are easy to hit.
            VStack(spacing: 0) {
                ForEach(Array(entry.sets.enumerated()), id: \.element.id) { index, set in
                    if isCardio {
                        cardioSetRow(entry: entry, set: set, index: index)
                    } else {
                        strengthSetRow(entry: entry, set: set, index: index, unit: unit)
                    }
                }
            }

            Button {
                withAnimation(.easeOut(duration: 0.15)) {
                    draft.addSet(entryId: entry.id)
                }
            } label: {
                Label("Add set", systemImage: "plus")
                    .font(.DS.sans(size: 13, weight: .medium))
                    .foregroundStyle(Color.DS.sageDeep)
                    .frame(minHeight: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if noteFieldEntryIds.contains(entry.id) {
                TextField(
                    "",
                    text: entryNoteBinding(entry),
                    prompt: Text("Notes (optional)")
                        .foregroundColor(Color.DS.ink.opacity(0.4)),
                    axis: .vertical
                )
                .font(.DS.sans(size: 13, weight: .regular))
                .foregroundStyle(Color.DS.ink)
                .lineLimit(1...3)
            }
        }
        .padding(12)
        // Softened Keep-style surface: translucent, borderless.
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2.opacity(0.7))
        )
    }

    private func entryMenu(_ entry: WorkoutEntry, isCardio: Bool) -> some View {
        Menu {
            if let exerciseId = entry.exerciseId {
                Button {
                    progressTarget = ProgressTarget(id: exerciseId, name: entry.name)
                } label: {
                    Label("View progress", systemImage: "chart.xyaxis.line")
                }
            }
            Button {
                if noteFieldEntryIds.contains(entry.id) {
                    noteFieldEntryIds.remove(entry.id)
                    draft.setEntryNote(entryId: entry.id, note: nil)
                } else {
                    noteFieldEntryIds.insert(entry.id)
                }
            } label: {
                Label(
                    noteFieldEntryIds.contains(entry.id) ? "Remove note" : "Add note",
                    systemImage: "text.alignleft"
                )
            }
            Button {
                cardioOverrides[entry.id] = !isCardio
            } label: {
                Label(
                    isCardio ? "Log weight & reps" : "Log time & distance",
                    systemImage: isCardio ? "dumbbell" : "stopwatch"
                )
            }
            Divider()
            Button(role: .destructive) {
                withAnimation(.easeOut(duration: 0.15)) {
                    draft.removeWorkoutEntry(id: entry.id)
                }
            } label: {
                Label("Remove exercise", systemImage: "trash")
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.ink.opacity(0.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .accessibilityLabel("\(entry.name) options")
    }

    // MARK: - Set rows

    private func strengthSetRow(entry: WorkoutEntry, set: WorkoutSet, index: Int, unit: WeightUnit) -> some View {
        HStack(spacing: 8) {
            setIndexBadge(index)
            WorkoutNumberField(
                placeholder: weightPlaceholder(for: entry, unit: unit),
                value: set.weightKg.map { unit.displayValue(fromKg: $0) },
                allowsDecimal: true
            ) { newDisplay in
                draft.updateSet(entryId: entry.id, setId: set.id) {
                    $0.weightKg = newDisplay.map { unit.kgValue(fromDisplay: $0) }
                }
            }
            .accessibilityIdentifier("workout.weightField")
            Text(unit.rawValue)
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.45))
            Text("×")
                .font(.DS.sans(size: 13, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.45))
            WorkoutNumberField(
                placeholder: repsPlaceholder(for: entry),
                value: set.reps.map(Double.init),
                allowsDecimal: false
            ) { newValue in
                draft.updateSet(entryId: entry.id, setId: set.id) {
                    $0.reps = newValue.map { Int($0.rounded()) }
                }
            }
            .accessibilityIdentifier("workout.repsField")
            Text("reps")
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.45))
            Spacer(minLength: 0)
            removeSetButton(entry: entry, set: set, index: index)
        }
    }

    private func cardioSetRow(entry: WorkoutEntry, set: WorkoutSet, index: Int) -> some View {
        let usesMiles = Locale.current.measurementSystem == .us
        return HStack(spacing: 8) {
            setIndexBadge(index)
            WorkoutNumberField(
                placeholder: "30",
                value: set.durationSeconds.map { Double($0) / 60.0 },
                allowsDecimal: true
            ) { minutes in
                draft.updateSet(entryId: entry.id, setId: set.id) {
                    $0.durationSeconds = minutes.map { Int(($0 * 60).rounded()) }
                }
            }
            Text("min")
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.45))
            WorkoutNumberField(
                placeholder: "—",
                value: set.distanceMeters.map { usesMiles ? $0 / 1609.344 : $0 / 1000.0 },
                allowsDecimal: true,
                fractionDigits: 2
            ) { display in
                draft.updateSet(entryId: entry.id, setId: set.id) {
                    $0.distanceMeters = display.map { usesMiles ? $0 * 1609.344 : $0 * 1000.0 }
                }
            }
            Text(usesMiles ? "mi" : "km")
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.45))
            Spacer(minLength: 0)
            removeSetButton(entry: entry, set: set, index: index)
        }
    }

    private func setIndexBadge(_ index: Int) -> some View {
        Text("\(index + 1)")
            .font(.DS.sans(size: 12, weight: .semibold))
            .foregroundStyle(Color.DS.ink.opacity(0.55))
            .frame(width: 22, height: 22)
            .background(Circle().fill(Color.DS.bg1.opacity(0.8)))
    }

    private func removeSetButton(entry: WorkoutEntry, set: WorkoutSet, index: Int) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15)) {
                draft.removeSet(entryId: entry.id, setId: set.id)
            }
        } label: {
            Image(systemName: "xmark")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(Color.DS.ink.opacity(0.5))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Remove set \(index + 1)")
    }

    // MARK: - Duration

    /// "How long did you train" — presets via Menu, wheels via sheet.
    /// Start time is the note's Time row; the caption shows the
    /// computed end so the start/end mental model stays visible.
    private var durationRow: some View {
        Menu {
            ForEach(WorkoutDuration.presetsMinutes, id: \.self) { minutes in
                Button(WorkoutDuration.formatted(seconds: minutes * 60)) {
                    draft.workoutDurationSeconds = minutes * 60
                }
            }
            Button("Custom…") { isDurationSheetPresented = true }
            if draft.workoutDurationSeconds != nil {
                Divider()
                Button("Clear", role: .destructive) {
                    draft.workoutDurationSeconds = nil
                }
            }
        } label: {
            HStack(spacing: 10) {
                Image(systemName: "stopwatch")
                    .font(.system(size: 14, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.55))
                Text("Duration")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 8)
                if let seconds = draft.workoutDurationSeconds {
                    VStack(alignment: .trailing, spacing: 1) {
                        Text(WorkoutDuration.formatted(seconds: seconds))
                            .font(.DS.body)
                            .foregroundStyle(Color.DS.ink)
                        if let end = endTimeLabel(durationSeconds: seconds) {
                            Text(end)
                                .font(.DS.sans(size: 11, weight: .regular))
                                .foregroundStyle(Color.DS.ink.opacity(0.5))
                        }
                    }
                } else {
                    Text("Not tracked")
                        .font(.DS.body)
                        .foregroundStyle(Color.DS.ink.opacity(0.5))
                }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.5))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2.opacity(0.55))
        )
        .sheet(isPresented: $isDurationSheetPresented) {
            WorkoutDurationSheet(durationSeconds: $draft.workoutDurationSeconds)
        }
    }

    /// "ends 8:23 AM" from the draft's start time + duration.
    private func endTimeLabel(durationSeconds: Int) -> String? {
        guard let start = draft.occurredAt else { return nil }
        let end = start.addingTimeInterval(TimeInterval(durationSeconds))
        return "ends " + end.formatted(.dateTime.hour().minute())
    }

    // MARK: - Add exercise

    private var addExerciseButton: some View {
        Button {
            isPickerPresented = true
        } label: {
            HStack(spacing: 6) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 15, weight: .medium))
                Text("Add exercise")
                    .font(.DS.sans(size: 14, weight: .semibold))
            }
            .foregroundStyle(Color.DS.sageDeep)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.DS.sageDeep.opacity(0.12))
            )
        }
        .buttonStyle(.plain)
    }

    // MARK: - Helpers

    /// Weights-vs-cardio input mode: explicit override → sets' shape →
    /// catalog muscle-group hint (cardio/flexibility tags default to
    /// time & distance).
    private func effectiveCardio(_ entry: WorkoutEntry) -> Bool {
        if let override = cardioOverrides[entry.id] { return override }
        if entry.looksLikeCardio { return true }
        if let exerciseId = entry.exerciseId,
           let exercise = ExerciseStore.shared.exercises.first(where: { $0.id == exerciseId }) {
            return exercise.muscleGroups.contains(.cardio) || exercise.muscleGroups.contains(.flexibility)
        }
        return false
    }

    private func lastLoggedCaption(for entry: WorkoutEntry, unit: WeightUnit) -> String? {
        guard let exerciseId = entry.exerciseId,
              let last = ExerciseStore.shared.lastLogged[exerciseId]
        else { return nil }
        var caption = "Last: \(last.date.formatted(.dateTime.month(.abbreviated).day()))"
        if let kg = last.weightKg {
            caption += " · \(unit.formattedWithUnit(fromKg: kg))"
            if let reps = last.reps { caption += " × \(reps)" }
        }
        return caption
    }

    /// Placeholder for a weight field: the exercise's last-logged top set,
    /// so a returning lifter sees what to beat.
    private func weightPlaceholder(for entry: WorkoutEntry, unit: WeightUnit) -> String {
        guard let exerciseId = entry.exerciseId,
              let kg = ExerciseStore.shared.lastLogged[exerciseId]?.weightKg
        else { return "0" }
        return unit.formatted(fromKg: kg)
    }

    private func repsPlaceholder(for entry: WorkoutEntry) -> String {
        guard let exerciseId = entry.exerciseId,
              let reps = ExerciseStore.shared.lastLogged[exerciseId]?.reps
        else { return "0" }
        return String(reps)
    }

    private func entryNoteBinding(_ entry: WorkoutEntry) -> Binding<String> {
        Binding(
            get: {
                draft.workoutEntries.first(where: { $0.id == entry.id })?.note ?? ""
            },
            set: { newValue in
                draft.setEntryNote(entryId: entry.id, note: newValue)
            }
        )
    }
}

// MARK: - Number field

/// Numeric input for set fields. Keeps a local text buffer so partial
/// input ("102.") survives re-renders: a binding straight to the model
/// would reformat on every keystroke and eat the decimal point.
///
/// The text is a rounded view of the value (102.06 kg reads as "225" lb).
/// Only something the user types is written back, so opening and saving a
/// workout can't quietly replace the exact number with the rounded one.
struct WorkoutNumberField: View {
    let placeholder: String
    let value: Double?
    let allowsDecimal: Bool
    var fractionDigits = 1
    let commit: (Double?) -> Void

    @State private var text = ""
    /// What the model last put in the field, as opposed to the user.
    @State private var shown: (text: String, value: Double?) = ("", nil)
    @FocusState private var isFocused: Bool

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(allowsDecimal ? .decimalPad : .numberPad)
            .focused($isFocused)
            .font(.DS.sans(size: 15, weight: .medium))
            .foregroundStyle(Color.DS.ink)
            .multilineTextAlignment(.center)
            .frame(width: 62)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.DS.bg1.opacity(0.8))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(Color.DS.border1, lineWidth: 0.5)
            )
            .frame(minHeight: 44)
            .contentShape(Rectangle())
            .onTapGesture { isFocused = true }
            .toolbar {
                // Number pads have no return key.
                if isFocused {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button("Done") { isFocused = false }
                            .fontWeight(.semibold)
                    }
                }
            }
            .onAppear { showModelValue() }
            .onChange(of: text) { _, newText in
                commit(newText == shown.text ? shown.value : Self.parse(newText))
            }
            .onChange(of: value) { _, newValue in
                // Changed elsewhere (a copied set, a unit switch). What the
                // user is typing comes back here too, give or take a unit
                // conversion; that must not reformat the field.
                let typed = Self.parse(text)
                if let typed, let newValue, abs(typed - newValue) < 0.001 { return }
                if typed == nil, newValue == nil { return }
                showModelValue()
            }
    }

    private func showModelValue() {
        shown = (Self.format(value, fractionDigits: fractionDigits), value)
        text = shown.text
    }

    static func format(_ value: Double?, fractionDigits: Int, locale: Locale = .current) -> String {
        value?.formatted(
            .number.precision(.fractionLength(0...fractionDigits)).grouping(.never).locale(locale)
        ) ?? ""
    }

    /// Locale-tolerant parse ("102,5" → 102.5). Empty/invalid → nil.
    static func parse(_ raw: String) -> Double? {
        let normalized = raw
            .trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        guard !normalized.isEmpty else { return nil }
        return Double(normalized)
    }
}

#Preview("Workout section") {
    ScrollView {
        WorkoutLogSection(draft: {
            let store = NoteDraftStore()
            store.selectedType = .workout
            store.workoutEntries = [
                WorkoutEntry(name: "Back Squat", sets: [
                    WorkoutSet(reps: 5, weightKg: 102.5),
                    WorkoutSet(reps: 5, weightKg: 102.5),
                ]),
                WorkoutEntry(name: "Treadmill Run", sets: [
                    WorkoutSet(durationSeconds: 1800, distanceMeters: 5000),
                ]),
            ]
            return store
        }())
        .padding(20)
    }
    .background(Color.DS.bg1)
}

/// Hours + minutes wheel picker for custom workout durations.
struct WorkoutDurationSheet: View {
    @Binding var durationSeconds: Int?
    @Environment(\.dismiss) private var dismiss

    @State private var hours: Int = 1
    @State private var minutes: Int = 0

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                Picker("Hours", selection: $hours) {
                    ForEach(0..<6, id: \.self) { Text("\($0) h").tag($0) }
                }
                .pickerStyle(.wheel)
                Picker("Minutes", selection: $minutes) {
                    ForEach(Array(stride(from: 0, to: 60, by: 5)), id: \.self) { Text("\($0) m").tag($0) }
                }
                .pickerStyle(.wheel)
            }
            .padding(.horizontal, 24)
            .navigationTitle("Workout duration")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Set") {
                        durationSeconds = hours * 3600 + minutes * 60
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .tint(Color.DS.sageDeep)
                    .disabled(hours == 0 && minutes == 0)
                }
            }
            .onAppear {
                if let existing = durationSeconds {
                    hours = existing / 3600
                    minutes = (existing % 3600) / 60 / 5 * 5
                }
            }
        }
        .presentationDetents([.height(320)])
        .presentationDragIndicator(.visible)
    }
}
