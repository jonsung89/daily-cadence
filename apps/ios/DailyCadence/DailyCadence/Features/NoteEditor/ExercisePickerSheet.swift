import SwiftUI

/// Exercise picker for the workout editor (wireframe Screen 3a).
///
/// Modern multi-select flow (Hevy/Strong convention): search + muscle-group
/// chips filter the catalog, tapping rows toggles checkmarks, one bottom
/// CTA adds every selected exercise to the draft. Typing a name with no
/// match surfaces a "Create" row that expands an inline mini-form (name +
/// muscle groups) — the catalog auto-builds from logging, per the product
/// spec's "structure emerges, not imposed."
struct ExercisePickerSheet: View {
    @Environment(\.dismiss) private var dismiss

    /// Called with the chosen exercises when the user taps the bottom CTA.
    let onAdd: ([Exercise]) -> Void

    @State private var query = ""
    @State private var selectedGroup: MuscleGroup? = nil
    @State private var selectedIds: [UUID] = []   // ordered — entries append in tap order

    /// Non-nil while the inline create form is open; holds the draft name.
    @State private var creatingName: String? = nil
    @State private var creatingGroups: Set<MuscleGroup> = []
    @State private var isCreating = false
    @State private var createError: String? = nil

    private var store: ExerciseStore { .shared }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                searchField
                groupChips
                Divider().background(Color.DS.border1)
                listContent
            }
            .background(Color.DS.bg1)
            .navigationTitle("Add exercise")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !selectedIds.isEmpty {
                    addButton
                }
            }
        }
        .presentationDetents([.large])
        .presentationDragIndicator(.visible)
        .task {
            guard let userId = AuthStore.shared.currentUserId else { return }
            if !store.hasLoaded {
                await store.load(userId: userId)
            }
        }
    }

    // MARK: - Search + filter

    private var searchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.45))
            TextField(
                "",
                text: $query,
                prompt: Text("Search exercises")
                    .foregroundColor(Color.DS.ink.opacity(0.4))
            )
            .font(.DS.sans(size: 15, weight: .regular))
            .foregroundStyle(Color.DS.ink)
            .autocorrectionDisabled()
            if !query.isEmpty {
                Button {
                    query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 14))
                        .foregroundStyle(Color.DS.ink.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 9)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.DS.bg2)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .stroke(Color.DS.border1, lineWidth: 0.5)
        )
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var groupChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                groupChip(title: "All", isActive: selectedGroup == nil) {
                    selectedGroup = nil
                }
                ForEach(MuscleGroup.allCases) { group in
                    groupChip(title: group.title, isActive: selectedGroup == group) {
                        selectedGroup = (selectedGroup == group) ? nil : group
                    }
                }
            }
            .padding(.horizontal, 16)
        }
        .padding(.bottom, 10)
    }

    private func groupChip(title: String, isActive: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.DS.sans(size: 13, weight: isActive ? .semibold : .regular))
                .foregroundStyle(isActive ? Color.DS.bg1 : Color.DS.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(
                    Capsule().fill(isActive ? Color.DS.sageDeep : Color.DS.bg2)
                )
                .overlay(
                    Capsule().stroke(isActive ? Color.clear : Color.DS.border1, lineWidth: 0.5)
                )
        }
        .buttonStyle(.plain)
    }

    // MARK: - List

    @ViewBuilder
    private var listContent: some View {
        let results = store.search(query, group: selectedGroup)
        ScrollView {
            LazyVStack(spacing: 0) {
                if store.isLoading && !store.hasLoaded {
                    HStack(spacing: 10) {
                        ProgressView().tint(Color.DS.sage)
                        Text("Loading your exercises…")
                            .font(.DS.sans(size: 14, weight: .regular))
                            .foregroundStyle(Color.DS.ink.opacity(0.55))
                    }
                    .padding(.vertical, 28)
                } else if let error = store.lastError, !store.hasLoaded {
                    loadErrorRow(error)
                }

                if showCreateRow {
                    createRow
                }
                if let creatingName {
                    createForm(name: creatingName)
                }

                ForEach(results) { exercise in
                    exerciseRow(exercise)
                    Divider()
                        .background(Color.DS.border1.opacity(0.6))
                        .padding(.leading, 48)
                }

                if store.hasLoaded && results.isEmpty && !showCreateRow {
                    emptyState
                }
            }
            .padding(.bottom, 12)
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func exerciseRow(_ exercise: Exercise) -> some View {
        let isSelected = selectedIds.contains(exercise.id)
        return Button {
            if isSelected {
                selectedIds.removeAll { $0 == exercise.id }
            } else {
                selectedIds.append(exercise.id)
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
        .accessibilityLabel("\(exercise.name)\(isSelected ? ", selected" : "")")
    }

    private func lastLoggedCaption(_ exercise: Exercise) -> String? {
        guard let last = store.lastLogged[exercise.id] else { return nil }
        let unit = AppPreferencesStore.shared.weightUnit
        var caption = "Last \(last.date.formatted(.dateTime.month(.abbreviated).day()))"
        if let kg = last.weightKg {
            caption += " · \(unit.formattedWithUnit(fromKg: kg))"
            if let reps = last.reps { caption += " × \(reps)" }
        }
        return caption
    }

    // MARK: - Create flow

    /// The "Create '<query>'" affordance shows when the user typed
    /// something that doesn't exactly match a live exercise and the
    /// create form isn't already open.
    private var showCreateRow: Bool {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        return creatingName == nil
            && !trimmed.isEmpty
            && store.hasLoaded
            && !store.hasExactMatch(for: trimmed)
    }

    private var createRow: some View {
        Button {
            creatingName = query.trimmingCharacters(in: .whitespacesAndNewlines)
            creatingGroups = selectedGroup.map { [$0] } ?? []
            createError = nil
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
            if let createError {
                Text(createError)
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.alert)
            }
            HStack(spacing: 10) {
                Button("Cancel") {
                    creatingName = nil
                    createError = nil
                }
                .font(.DS.sans(size: 14, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.6))
                .buttonStyle(.plain)
                Button {
                    Task { await createExercise(name: name) }
                } label: {
                    HStack(spacing: 6) {
                        if isCreating { ProgressView().tint(Color.DS.bg1).scaleEffect(0.8) }
                        Text("Create & select")
                            .font(.DS.sans(size: 14, weight: .semibold))
                    }
                    .foregroundStyle(Color.DS.bg1)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(Color.DS.sageDeep))
                }
                .buttonStyle(.plain)
                .disabled(isCreating)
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

    private func createExercise(name: String) async {
        guard let userId = AuthStore.shared.currentUserId else {
            createError = "Not signed in yet — try again in a second."
            return
        }
        isCreating = true
        defer { isCreating = false }
        do {
            let exercise = try await store.createOrExisting(
                name: name,
                muscleGroups: Array(creatingGroups),
                userId: userId
            )
            if !selectedIds.contains(exercise.id) {
                selectedIds.append(exercise.id)
            }
            creatingName = nil
            createError = nil
            query = ""
        } catch {
            createError = "Couldn't create that exercise. Check your connection and try again."
        }
    }

    // MARK: - States

    private func loadErrorRow(_ message: String) -> some View {
        VStack(spacing: 8) {
            Text("Couldn't load your exercises.")
                .font(.DS.sans(size: 14, weight: .medium))
                .foregroundStyle(Color.DS.ink)
            Text(message)
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.5))
                .multilineTextAlignment(.center)
            Button("Retry") {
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
            Text(query.isEmpty ? "No exercises yet" : "No matches")
                .font(.DS.sans(size: 15, weight: .medium))
                .foregroundStyle(Color.DS.ink.opacity(0.7))
            Text(query.isEmpty
                 ? "Search for one to create it — your library builds itself as you log."
                 : "Keep typing to create a new exercise with this name.")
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
            let byId = Dictionary(uniqueKeysWithValues: store.exercises.map { ($0.id, $0) })
            let picked = selectedIds.compactMap { byId[$0] }
            onAdd(picked)
            dismiss()
        } label: {
            Text(selectedIds.count == 1 ? "Add 1 exercise" : "Add \(selectedIds.count) exercises")
                .font(.DS.sans(size: 16, weight: .semibold))
                .foregroundStyle(Color.DS.bg1)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 14)
                .background(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.DS.sageDeep)
                )
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 4)
        .background(.ultraThinMaterial)
    }
}

#Preview {
    ExercisePickerSheet { _ in }
}
