import SwiftUI

/// The class part of the workout page: which one, and how hard it was.
struct WorkoutActivitySection: View {
    @Bindable var draft: NoteDraftStore
    /// Classes done before, latest first.
    let recent: [String]
    let onRemove: () -> Void

    @State private var isPickerPresented = false

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                WorkoutHeader("Class or activity") {
                    HStack(spacing: 16) {
                        WorkoutHeaderButton("See all") { isPickerPresented = true }
                        Button(action: onRemove) {
                            Image(systemName: "xmark")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(Color.DS.ink.opacity(0.6))
                                .frame(minWidth: 28, minHeight: 44)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Remove class")
                    }
                }
                // Each chip is 36pt with 4pt of tap area above and below.
                FlowLayout(spacing: 8, rowSpacing: 0, alignment: .leading) {
                    ForEach(WorkoutActivity.choices(recent: recent, picked: draft.workoutActivity), id: \.self) { name in
                        chip(name)
                    }
                }
            }
            if draft.workoutActivity != nil { effort }
        }
        .sheet(isPresented: $isPickerPresented) {
            WorkoutActivityPickerSheet(picked: draft.workoutActivity) { draft.setActivity($0) }
        }
    }

    private func chip(_ name: String) -> some View {
        let isPicked = draft.workoutActivity == name
        return Button {
            withAnimation(.easeOut(duration: 0.15)) { draft.setActivity(isPicked ? nil : name) }
        } label: {
            Text(name)
                .font(.DS.sans(size: 14, weight: .medium))
                .foregroundStyle(isPicked ? Color.DS.bg2 : Color.DS.ink)
                .padding(.horizontal, 14)
                .frame(minHeight: 36)
                .background(Capsule().fill(isPicked ? Color.DS.sageDeep : Color.DS.bg2.opacity(0.7)))
                .padding(.vertical, 4)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
    }

    private var effort: some View {
        VStack(alignment: .leading, spacing: 4) {
            WorkoutHeader("How hard was it?") {
                if draft.workoutEffort != nil {
                    WorkoutHeaderButton("Clear") { draft.workoutEffort = nil }
                }
            }
            Picker("How hard was it?", selection: $draft.workoutEffort) {
                ForEach(WorkoutEffort.allCases) { effort in
                    Text(effort.title).tag(WorkoutEffort?.some(effort))
                }
            }
            .pickerStyle(.segmented)
            .controlSize(.large)
        }
    }
}

/// A heading on the workout page, with room for a button on the right.
struct WorkoutHeader<Trailing: View>: View {
    let title: String
    let trailing: Trailing

    init(_ title: String, @ViewBuilder trailing: () -> Trailing = { EmptyView() }) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack {
            Text(title)
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            trailing
        }
        .frame(minHeight: 44)
    }
}

struct WorkoutHeaderButton: View {
    let title: String
    let action: () -> Void

    init(_ title: String, action: @escaping () -> Void) {
        self.title = title
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.DS.sans(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.sageDeep)
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Every class and activity, with search. Anything else can be typed in.
struct WorkoutActivityPickerSheet: View {
    let picked: String?
    let onPick: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    private var groups: [WorkoutActivity.Group] {
        let words = query.split(whereSeparator: \.isWhitespace)
        return WorkoutActivity.groups.compactMap { group in
            let matches = group.activities.filter { activity in
                words.allSatisfy { activity.name.localizedStandardContains($0) }
            }
            return matches.isEmpty ? nil : .init(title: group.title, activities: matches)
        }
    }

    /// What was typed, when the list doesn't have it.
    private var newName: String? {
        guard let name = WorkoutActivity.name(from: query),
              !WorkoutActivity.groups.contains(where: { $0.activities.contains { $0.name == name } })
        else { return nil }
        return name
    }

    var body: some View {
        NavigationStack {
            List {
                if let newName {
                    row("Use “\(newName)”", systemImage: "plus.circle", isPicked: false) { pick(newName) }
                }
                ForEach(groups) { group in
                    Section(group.title) {
                        ForEach(group.activities) { activity in
                            row(activity.name, systemImage: activity.systemImage, isPicked: activity.name == picked) {
                                pick(activity.name)
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Color.DS.bg1)
            .navigationTitle("Class or activity")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, prompt: "Search or type your own")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDragIndicator(.visible)
    }

    private func pick(_ name: String) {
        onPick(name)
        dismiss()
    }

    private func row(_ title: String, systemImage: String, isPicked: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: systemImage)
                    .font(.system(size: 18))
                    .foregroundStyle(Color.DS.sageDeep)
                    .frame(width: 28)
                    .accessibilityHidden(true)
                Text(title)
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Spacer(minLength: 0)
                if isPicked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isPicked ? .isSelected : [])
        .listRowBackground(Color.DS.bg2)
    }
}
