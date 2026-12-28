import SwiftUI

/// Exercise picker for the workout editor (wireframe Screen 3a).
///
/// Search and muscle-group chips narrow the list, tapping rows ticks them,
/// and one button adds everything that's ticked. The user's own exercises
/// come first, then common ones they haven't used. A name that's in neither
/// can be created. All of it works without a connection.
struct ExercisePickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Called with the chosen exercises when the user taps the bottom CTA.
    let onAdd: ([Exercise]) -> Void
    /// For "Last" under each name.
    var history = WorkoutHistory()

    @State private var query = ""
    @State private var selectedGroup: MuscleGroup? = nil
    /// In the order they were tapped, which is the order they're added in.
    @State private var selected: [Exercise] = []

    /// Non-nil while the inline create form is open; holds the draft name.
    @State private var creatingName: String? = nil
    @State private var creatingGroups: Set<MuscleGroup> = []

    private var store: ExerciseStore { .shared }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                groupChips
                Divider().background(Color.DS.border1)
                listContent
            }
            .background(Color.DS.bg1)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(
                text: $query,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "Search exercises"
            )
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !selected.isEmpty {
                    addButton
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            guard let userId = AuthStore.shared.currentUserId else { return }
            if store.needsLoad {
                await store.load(userId: userId)
            }
        }
    }

    // MARK: - Search + filter

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                FilterChip(title: "All", isOn: selectedGroup == nil) {
                    selectedGroup = nil
                }
                ForEach(MuscleGroup.allCases) { group in
                    FilterChip(title: group.title, isOn: selectedGroup == group) {
                        selectedGroup = (selectedGroup == group) ? nil : group
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.vertical, 4)
    }

    // MARK: - List

    @ViewBuilder
    private var listContent: some View {
        let results = store.search(query, group: selectedGroup)
        let suggestions = store.suggestions(query, group: selectedGroup)
        ScrollView {
            LazyVStack(spacing: 0) {
                if store.isLoading && !store.hasLoaded && store.exercises.isEmpty {
                    HStack(spacing: 10) {
                        ProgressView().tint(Color.DS.sage)
                        Text("Loading your exercises…")
                            .font(.DS.sans(size: 14, weight: .regular))
                            .foregroundStyle(Color.DS.ink.opacity(0.55))
                    }
                    .padding(.vertical, 28)
                } else if store.loadFailed && store.exercises.isEmpty {
                    loadErrorRow
                }

                if showCreateRow {
                    createRow
                }
                if let creatingName {
                    createForm(name: creatingName)
                }

                if !results.isEmpty { section("Your exercises", results) }
                if !suggestions.isEmpty { section("Common exercises", suggestions) }

                if results.isEmpty && suggestions.isEmpty && !showCreateRow && creatingName == nil {
                    emptyState
                }
            }
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    @ViewBuilder
    private func section(_ title: String, _ exercises: [Exercise]) -> some View {
        SectionLabel(title)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 4)
        ForEach(exercises) { exercise in
            exerciseRow(exercise)
            Divider()
                .background(Color.DS.border1.opacity(0.6))
                .padding(.leading, 48)
        }
    }

    private func exerciseRow(_ exercise: Exercise) -> some View {
        let isSelected = selected.contains { $0.id == exercise.id }
        return Button {
            if isSelected {
                selected.removeAll { $0.id == exercise.id }
            } else {
                selected.append(exercise)
            }
        } label: {
            HStack(spacing: 12) {
                Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(isSelected ? Color.DS.sageDeep : Color.DS.ink.opacity(0.25))
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name)
                        .font(.DS.sans(size: 15, weight: .medium))
                        .foregroundStyle(Color.DS.ink)
                    HStack(spacing: 6) {
                        if !exercise.muscleGroups.isEmpty {
                            Text(exercise.muscleGroups.map(\.title).joined(separator: " · "))
                                .font(.DS.sans(size: 11, weight: .regular))
                                .foregroundStyle(Color.DS.ink.opacity(0.45))
                        }
                        if let caption = lastLoggedCaption(exercise) {
                            Text(caption)
                                .font(.DS.sans(size: 11, weight: .regular))
                                .foregroundStyle(Color.DS.ink.opacity(0.45))
                        }
                    }
                }
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(exercise.name)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func lastLoggedCaption(_ exercise: Exercise) -> String? {
        if let session = history.lastSessions[exercise.id] { return session.caption }
        return store.lastLogged[exercise.id]?.caption
    }

    // MARK: - Create flow

    /// The "Create '<query>'" affordance shows when the user typed
    /// something that doesn't exactly match a live exercise and the
    /// create form isn't already open.
    private var showCreateRow: Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return creatingName == nil
            && !(store.isLoading && !store.hasLoaded)
            && store.canCreate(trimmed)
    }

    private var createRow: some View {
        Button {
            creatingName = query.trimmingCharacters(in: .whitespacesAndNewlines)
            creatingGroups = selectedGroup.map { [$0] } ?? []
        } label: {
            HStack(spacing: 12) {
                Image(systemName: "plus.circle.fill")
                    .font(.system(size: 20, weight: .regular))
                    .foregroundStyle(Color.DS.sageDeep)
                Text("Create \u{201C}\(query.trimmingCharacters(in: .whitespacesAndNewlines))\u{201D}")
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.sageDeep)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func createForm(name: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("New exercise: \(name)")
                .font(.DS.sans(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
            Text("Muscle groups")
                .font(.DS.sans(size: 11, weight: .bold))
                .textCase(.uppercase)
                .tracking(1.1)
                .foregroundStyle(Color.DS.fg2)
            FlowLayout(spacing: 8) {
                ForEach(MuscleGroup.allCases) { group in
                    let isOn = creatingGroups.contains(group)
                    Button {
                        if isOn { creatingGroups.remove(group) } else { creatingGroups.insert(group) }
                    } label: {
                        Text(group.title)
                            .font(.DS.sans(size: 12, weight: isOn ? .semibold : .regular))
                            .foregroundStyle(isOn ? Color.DS.bg1 : Color.DS.ink)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(isOn ? Color.DS.sageDeep : Color.DS.bg2))
                            .overlay(Capsule().stroke(isOn ? Color.clear : Color.DS.border1, lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack(spacing: 10) {
                Button("Cancel") {
                    creatingName = nil
                }
                .font(.DS.sans(size: 14, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.6))
                .buttonStyle(.plain)
                Button {
                    createExercise(name: name)
                } label: {
                    Text("Create & select")
                        .font(.DS.sans(size: 14, weight: .semibold))
                    .foregroundStyle(Color.DS.bg1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.DS.sageDeep))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Color.DS.bg2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(Color.DS.border1, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }

    private func createExercise(name: String) {
        let exercise = store.add(
            name: name, muscleGroups: MuscleGroup.allCases.filter { creatingGroups.contains($0) }
        )
        if !selected.contains(where: { $0.id == exercise.id }) { selected.append(exercise) }
        creatingName = nil
        query = ""
    }

    // MARK: - States

    private var loadErrorRow: some View {
        VStack(spacing: 8) {
            Text("Couldn't load your exercises.")
                .font(.DS.sans(size: 14, weight: .medium))
                .foregroundStyle(Color.DS.ink)
            Text("You can still add from the list below, or create one.")
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.65))
                .multilineTextAlignment(.center)
            Button("Try again") {
                Task {
                    guard let userId = AuthStore.shared.currentUserId else { return }
                    await store.load(userId: userId)
                }
            }
            .font(.DS.sans(size: 14, weight: .semibold))
            .foregroundStyle(Color.DS.sageDeep)
            .buttonStyle(.plain)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 24)
        .padding(.horizontal, 32)
    }

    private var emptyState: some View {
        VStack(spacing: 6) {
            Image(systemName: "dumbbell")
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(Color.DS.ink.opacity(0.3))
            Text("No matches")
                .font(.DS.sans(size: 15, weight: .medium))
                .foregroundStyle(Color.DS.ink.opacity(0.7))
            Text("Try another word or muscle group.")
                .font(.DS.sans(size: 13, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.5))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36)
        .padding(.horizontal, 32)
    }

    // MARK: - Bottom CTA

    private var addButton: some View {
        Button {
            // A common exercise joins the user's list the first time it's used.
            let own = Set(store.exercises.map(\.id))
            onAdd(selected.map { own.contains($0.id) ? $0 : store.add(name: $0.name, muscleGroups: $0.muscleGroups) })
            dismiss()
        } label: {
            Text(selected.count == 1 ? "Add 1 exercise" : "Add \(selected.count) exercises")
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.bg1)
                .frame(maxWidth: .infinity)
        }
        .buttonStyle(.glassProminent)
        .controlSize(.large)
        .tint(Color.DS.sageDeep)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
    }
}

#Preview {
    ExercisePickerSheet { _ in }
}
