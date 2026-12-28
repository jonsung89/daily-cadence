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
/// - Nothing logged yet: past workouts to repeat, then two ways to start
///   fresh, with exercises or with a class (`WorkoutActivitySection`)
/// - one `entryCard` per `WorkoutEntry` (header + set rows + add-set)
/// - "+ Add exercise" → `ExercisePickerSheet` (Screen 3a)
/// - A blank set shows last time's numbers as a hint. They aren't logged
///   until the user takes them over, for one set or the whole exercise.
/// - lb/kg toggle persists app-wide via `AppPreferencesStore.weightUnit`
struct WorkoutLogSection: View {
    @Bindable var draft: NoteDraftStore
    /// When this workout is, so "last time" means the one before it.
    var date: Date = .now
    /// The note being edited, which isn't its own "last time".
    var noteId: UUID? = nil
    /// Tells the editor when the number pad is up.
    var isEnteringNumbers: Binding<Bool> = .constant(false)

    /// Rebuilt when notes change, not on every keystroke.
    @State private var history = WorkoutHistory()
    @State private var isRepeatPickerPresented = false
    @FocusState private var focusedField: WorkoutField?
    @Environment(\.dynamicTypeSize) private var typeSize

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

    /// The class choices are open, though none is picked yet.
    @State private var isChoosingActivity = false

    struct ProgressTarget: Identifiable {
        let id: UUID       // exercise id
        let name: String
    }

    var body: some View {
        let unit = AppPreferencesStore.shared.weightUnit
        VStack(alignment: .leading, spacing: 16) {
            if !draft.workoutEntries.isEmpty {
                exercises(unit: unit)
                // Below the exercises, where the button that opens it is.
                if showsActivity { activitySection }
            } else if showsActivity {
                activitySection
                entryButton("Add exercise", systemImage: "plus") { isPickerPresented = true }
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    if !history.workouts.isEmpty { pastWorkouts }
                    startFresh
                }
            }
        }
        .toolbar { keyboardControls }
        .onChange(of: focusedField) { _, field in isEnteringNumbers.wrappedValue = field != nil }
        .task(id: HistoryKey(date: date, library: LibraryStore.shared)) {
            history = WorkoutHistory(notes: LibraryStore.shared.entries.map(\.note), before: date, excluding: noteId)
        }
        .task {
            // For "last time" on a phone that hasn't read Library yet, and to
            // tell time-based exercises from weights.
            if ExerciseStore.shared.needsLoad, let userId = AuthStore.shared.currentUserId {
                await ExerciseStore.shared.load(userId: userId)
            }
        }
        .sheet(isPresented: $isPickerPresented) {
            ExercisePickerSheet(onAdd: { picked in
                for exercise in picked {
                    draft.addWorkoutEntry(exercise: exercise)
                }
            }, history: history)
        }
        .sheet(isPresented: $isRepeatPickerPresented) {
            RepeatWorkoutSheet(workouts: history.workouts, onPick: repeatWorkout)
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

    private var activitySection: some View {
        WorkoutActivitySection(draft: draft, recent: history.activities) {
            withAnimation(.easeOut(duration: 0.2)) {
                isChoosingActivity = false
                draft.setActivity(nil)
            }
        }
    }

    private var showsActivity: Bool { isChoosingActivity || draft.workoutActivity != nil }

    private func exercises(unit: WeightUnit) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            WorkoutHeader("Exercises") { unitToggle(current: unit) }

            ForEach(draft.workoutEntries) { entry in
                entryCard(entry, unit: unit)
            }

            Text(draft.workoutEntries.summaryLine)
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.55))
                .padding(.leading, 2)

            addExerciseButton
            if !showsActivity {
                entryButton("Add a class or activity", systemImage: "figure.yoga") { isChoosingActivity = true }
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
        let last = history.lastSession(of: entry)
        // Sets that hold nothing in the fields on screen are no use as hints.
        let lastSets = (last?.sets ?? []).map { $0.showing(cardio: isCardio) }.filter { !$0.isEmpty }
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(entry.name)
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                    if let caption = lastCaption(for: entry, last: last) {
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
                    let hint = hint(for: entry, at: index, in: lastSets, cardio: isCardio)
                    if isCardio {
                        cardioSetRow(entry: entry, set: set, index: index, hint: hint)
                    } else {
                        strengthSetRow(entry: entry, set: set, index: index, unit: unit, hint: hint)
                    }
                }
            }

            HStack(spacing: 20) {
                entryButton("Add set", systemImage: "plus") { draft.addSet(entryId: entry.id) }
                if !lastSets.isEmpty, entry.sets.allSatisfy(\.isEmpty) {
                    entryButton(
                        lastSets.count == 1 ? "Use last set" : "Use last \(lastSets.count) sets",
                        systemImage: "clock.arrow.circlepath"
                    ) { draft.useSets(lastSets, entryId: entry.id) }
                }
            }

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

    private func entryButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15), action)
        } label: {
            Label(title, systemImage: systemImage)
                .font(.DS.sans(size: 13, weight: .medium))
                .foregroundStyle(Color.DS.sageDeep)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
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

    private func strengthSetRow(entry: WorkoutEntry, set: WorkoutSet, index: Int, unit: WeightUnit, hint: WorkoutSet?) -> some View {
        HStack(spacing: 8) {
            setMenu(entry: entry, set: set, index: index, hint: hint)
            WorkoutNumberField(
                field: WorkoutField(setId: set.id, kind: .weight), focus: $focusedField,
                placeholder: hint?.weightKg.map { unit.formatted(fromKg: $0) } ?? "0",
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
                field: WorkoutField(setId: set.id, kind: .reps), focus: $focusedField,
                placeholder: hint?.reps.map(String.init) ?? "0",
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
            trailingButton(entry: entry, set: set, index: index, hint: hint)
        }
    }

    private func cardioSetRow(entry: WorkoutEntry, set: WorkoutSet, index: Int, hint: WorkoutSet?) -> some View {
        let usesMiles = usesMiles
        return HStack(spacing: 8) {
            setMenu(entry: entry, set: set, index: index, hint: hint)
            WorkoutNumberField(
                field: WorkoutField(setId: set.id, kind: .minutes), focus: $focusedField,
                placeholder: WorkoutNumberField.format(hint?.durationSeconds.map { Double($0) / 60 } ?? 30, fractionDigits: 1),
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
                field: WorkoutField(setId: set.id, kind: .distance), focus: $focusedField,
                placeholder: hint?.distanceMeters.map { WorkoutNumberField.format($0 / distanceUnit, fractionDigits: 2) } ?? "0",
                value: set.distanceMeters.map { $0 / distanceUnit },
                allowsDecimal: true,
                fractionDigits: 2
            ) { display in
                draft.updateSet(entryId: entry.id, setId: set.id) {
                    $0.distanceMeters = display.map { $0 * distanceUnit }
                }
            }
            Text(usesMiles ? "mi" : "km")
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.45))
            Spacer(minLength: 0)
            trailingButton(entry: entry, set: set, index: index, hint: hint)
        }
    }

    /// The set's number, and what can be done with it.
    private func setMenu(entry: WorkoutEntry, set: WorkoutSet, index: Int, hint: WorkoutSet?) -> some View {
        Menu {
            if let hint, set.filled(from: hint) != set {
                Button("Use last time’s numbers", systemImage: "clock.arrow.circlepath") {
                    fill(entry: entry, set: set, from: hint)
                }
            }
            Button("Duplicate set", systemImage: "plus.square.on.square") {
                draft.duplicateSet(entryId: entry.id, setId: set.id)
            }
            Button("Remove set", systemImage: "trash", role: .destructive) {
                draft.removeSet(entryId: entry.id, setId: set.id)
            }
        } label: {
            Text("\(index + 1)")
                .font(.DS.sans(size: 12, weight: .semibold))
                .foregroundStyle(Color.DS.ink.opacity(0.65))
                .frame(width: 24, height: 24)
                .background(Circle().fill(Color.DS.bg1.opacity(0.8)))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Set \(index + 1) options")
    }

    /// Takes over last time's numbers while there are gaps to fill, and
    /// removes the set once there aren't. The set's menu always has both.
    @ViewBuilder
    private func trailingButton(entry: WorkoutEntry, set: WorkoutSet, index: Int, hint: WorkoutSet?) -> some View {
        if let hint, set.filled(from: hint) != set {
            rowButton("clock.arrow.circlepath", size: 15, color: Color.DS.sageDeep) {
                fill(entry: entry, set: set, from: hint)
            }
            .accessibilityLabel("Use last time’s numbers for set \(index + 1)")
        } else {
            rowButton("xmark", size: 10, color: Color.DS.ink.opacity(0.5)) {
                draft.removeSet(entryId: entry.id, setId: set.id)
            }
            .accessibilityLabel("Remove set \(index + 1)")
        }
    }

    private func rowButton(_ icon: String, size: CGFloat, color: Color, action: @escaping () -> Void) -> some View {
        Button {
            withAnimation(.easeOut(duration: 0.15), action)
        } label: {
            Image(systemName: icon)
                .font(.system(size: size, weight: .semibold))
                .foregroundStyle(color)
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func fill(entry: WorkoutEntry, set: WorkoutSet, from hint: WorkoutSet) {
        draft.updateSet(entryId: entry.id, setId: set.id) { $0 = $0.filled(from: hint) }
    }

    // MARK: - Keyboard

    /// Above the number pad: smaller, bigger, next field, done.
    @ToolbarContentBuilder
    private var keyboardControls: some ToolbarContent {
        // Only while a number is being typed; the title and message have
        // their own keyboard.
        if let focusedField {
            ToolbarItemGroup(placement: .keyboard) {
                Button("Less", systemImage: "minus") { step(focusedField, by: -1) }
                Button("More", systemImage: "plus") { step(focusedField, by: 1) }
                Spacer()
                if let next = field(after: focusedField) {
                    Button("Next") { self.focusedField = next }
                }
                Button("Done") { self.focusedField = nil }
                    .fontWeight(.semibold)
            }
        }
    }

    /// Every number field, top to bottom.
    private var fields: [WorkoutField] {
        draft.workoutEntries.flatMap { entry in
            let kinds: [WorkoutField.Kind] = effectiveCardio(entry) ? [.minutes, .distance] : [.weight, .reps]
            return entry.sets.flatMap { set in kinds.map { WorkoutField(setId: set.id, kind: $0) } }
        }
    }

    private func field(after field: WorkoutField) -> WorkoutField? {
        let all = fields
        guard let index = all.firstIndex(of: field), index + 1 < all.count else { return nil }
        return all[index + 1]
    }

    /// One plate, rep, minute or tenth up or down. A blank field starts from
    /// last time's number.
    private func step(_ field: WorkoutField, by direction: Double) {
        guard let entry = draft.workoutEntries.first(where: { $0.sets.contains { $0.id == field.setId } }),
              let index = entry.sets.firstIndex(where: { $0.id == field.setId }) else { return }
        let isCardio = effectiveCardio(entry)
        let lastSets = (history.lastSession(of: entry)?.sets ?? [])
            .map { $0.showing(cardio: isCardio) }.filter { !$0.isEmpty }
        let start = hint(for: entry, at: index, in: lastSets, cardio: isCardio).map(entry.sets[index].filled) ?? entry.sets[index]
        let unit = AppPreferencesStore.shared.weightUnit
        draft.updateSet(entryId: entry.id, setId: field.setId) { set in
            switch field.kind {
            case .weight:
                let shown = ((start.weightKg.map(unit.displayValue) ?? 0) * 10).rounded() / 10
                set.weightKg = unit.kgValue(fromDisplay: max(0, shown + direction * unit.step))
            case .reps:
                set.reps = max(0, (start.reps ?? 0) + Int(direction))
            case .minutes:
                set.durationSeconds = max(0, (start.durationSeconds ?? 0) + Int(direction) * 60)
            case .distance:
                let shown = ((start.distanceMeters ?? 0) / distanceUnit * 100).rounded() / 100
                set.distanceMeters = max(0, shown + direction * 0.1) * distanceUnit
            }
        }
    }

    // MARK: - Repeating a workout

    /// The latest workouts, one tap from being today's. Goes away once the
    /// workout has something in it.
    private var pastWorkouts: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkoutHeader("Repeat a past workout") {
                if history.workouts.count > 2 {
                    WorkoutHeaderButton("See all") { isRepeatPickerPresented = true }
                }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(history.workouts.prefix(8)) { workout in
                        PastWorkoutCard(workout: workout) { repeatWorkout(workout) }
                            .frame(maxHeight: .infinity)
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.viewAligned)
            .contentMargins(.horizontal, 20, for: .scrollContent)
            // Out to the edges of the screen, past the form's margins.
            .padding(.horizontal, -20)
        }
    }

    private var startFresh: some View {
        VStack(alignment: .leading, spacing: 0) {
            WorkoutHeader(history.workouts.isEmpty ? "What did you do?" : "Or start fresh")
            let layout = typeSize.isAccessibilitySize
                ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))
            layout {
                startTile("Add exercise", caption: "Sets, reps, weight", systemImage: "dumbbell.fill") {
                    isPickerPresented = true
                }
                startTile("Class or activity", caption: "Yoga, Pilates, HIIT", systemImage: "figure.yoga") {
                    withAnimation(.easeOut(duration: 0.2)) { isChoosingActivity = true }
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func startTile(
        _ title: String, caption: String, systemImage: String, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(Color.DS.sageDeep)
                    .frame(height: 26)
                    .padding(.bottom, 3)
                Text(title)
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                Text(caption)
                    .font(.DS.sans(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.6))
            }
            .multilineTextAlignment(.leading)
            .padding(14)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.DS.bg2.opacity(0.7))
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityHint(caption)
    }

    private func repeatWorkout(_ workout: MockNote) {
        withAnimation(.easeOut(duration: 0.2)) { draft.repeatWorkout(workout) }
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
        if let last = history.lastSession(of: entry) {
            return WorkoutEntry(name: "", sets: last.sets).looksLikeCardio
        }
        if let exerciseId = entry.exerciseId,
           let exercise = ExerciseStore.shared.exercises.first(where: { $0.id == exerciseId }) {
            return exercise.muscleGroups.contains(.cardio) || exercise.muscleGroups.contains(.flexibility)
        }
        return false
    }

    /// Last time's numbers for this row. Without Library's notes, the top set
    /// the server reported.
    private func hint(for entry: WorkoutEntry, at index: Int, in lastSets: [WorkoutSet], cardio: Bool) -> WorkoutSet? {
        if !lastSets.isEmpty { return lastSets[min(index, lastSets.count - 1)] }
        guard !cardio, let id = entry.exerciseId, let last = ExerciseStore.shared.lastLogged[id] else { return nil }
        return WorkoutSet(reps: last.reps, weightKg: last.weightKg)
    }

    private func lastCaption(for entry: WorkoutEntry, last: WorkoutHistory.Session?) -> String? {
        last?.caption ?? entry.exerciseId.flatMap { ExerciseStore.shared.lastLogged[$0] }?.caption
    }

    private var usesMiles: Bool { Locale.current.measurementSystem == .us }
    /// Meters in the distance unit on screen.
    private var distanceUnit: Double { usesMiles ? 1609.344 : 1000 }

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

/// One number in the workout, for moving the keyboard between them.
struct WorkoutField: Hashable {
    enum Kind { case weight, reps, minutes, distance }
    let setId: UUID
    let kind: Kind
}

/// What the history depends on. `date` follows the clock in a new workout, so
/// only its minute counts.
private struct HistoryKey: Equatable {
    let minute: Int
    let hasLoaded: Bool
    let count: Int

    init(date: Date, library: LibraryStore) {
        minute = Int(date.timeIntervalSinceReferenceDate / 60)
        hasLoaded = library.hasLoaded
        count = library.entries.count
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
    let field: WorkoutField
    let focus: FocusState<WorkoutField?>.Binding
    let placeholder: String
    let value: Double?
    let allowsDecimal: Bool
    var fractionDigits = 1
    let commit: (Double?) -> Void

    @State private var text = ""
    /// What the model last put in the field, as opposed to the user.
    @State private var shown: (text: String, value: Double?) = ("", nil)

    var body: some View {
        TextField(placeholder, text: $text)
            .keyboardType(allowsDecimal ? .decimalPad : .numberPad)
            .focused(focus, equals: field)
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
            .onTapGesture { focus.wrappedValue = field }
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
