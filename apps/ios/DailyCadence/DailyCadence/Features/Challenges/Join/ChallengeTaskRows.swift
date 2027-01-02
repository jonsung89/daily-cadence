import SwiftUI

/// The same task editor is used before joining and in challenge settings.
struct ChallengeTaskRows: View {
    @Binding var tasks: [ChallengeTask]
    let color: ChallengeColor
    var allowsEmpty = false

    @Environment(\.dynamicTypeSize) private var type
    @State private var selected: ChallengeTask?
    @State private var showsOrder = false

    var body: some View {
        VStack(spacing: 0) {
            ForEach(tasks) { task in
                Button { selected = task } label: {
                    ChallengeJoinRow(title: task.name, symbol: task.kind.symbol, value: task.joinAmountText, chevron: true, color: color)
                }
                .buttonStyle(.plain)
                ChallengeJoinDivider(color: color)
            }
            taskActions
        }
        .sheet(item: $selected, content: editor)
        .sheet(isPresented: $showsOrder) { orderSheet }
    }

    private var taskActions: some View {
        let layout = type.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0))
            : AnyLayout(HStackLayout(spacing: 8))
        return layout {
            if tasks.count < ChallengeJoinDraft.maxTasks {
                Button { selected = ChallengeTask(kind: .other, name: "") } label: {
                    Label("Add a task", systemImage: "plus")
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .foregroundStyle(color.accent)
                        .padding(.vertical, 7)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else {
                Text("12 tasks maximum")
                    .font(.DS.sans(size: 13))
                    .foregroundStyle(color.secondary)
                    .padding(.vertical, 7)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            }
            if tasks.count > 1 {
                Button { showsOrder = true } label: {
                    Text("Reorder")
                        .font(.DS.sans(size: 13, weight: .semibold))
                        .foregroundStyle(color.accent)
                        .padding(.vertical, 7)
                        .frame(minWidth: 44, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Reorder tasks")
            }
        }
    }

    private func editor(_ task: ChallengeTask) -> some View {
        // Only the add button opens a blank task. A task removed elsewhere must stay removed.
        let isNew = task.name.isEmpty
        return ChallengeTaskEditor(task: task, isNew: isNew, canRemove: allowsEmpty || tasks.count > 1, color: color) { updated in
            if let index = tasks.firstIndex(where: { $0.id == updated.id }) {
                tasks[index] = updated
            } else if isNew, tasks.count < ChallengeJoinDraft.maxTasks {
                tasks.append(updated)
            }
            selected = nil
        } onRemove: {
            if allowsEmpty || tasks.count > 1 { tasks.removeAll { $0.id == task.id } }
            selected = nil
        }
    }

    private var orderSheet: some View {
        NavigationStack {
            List {
                ForEach(tasks) { task in
                    Label(task.name, systemImage: task.kind.symbol)
                        .frame(minHeight: 44)
                        .listRowBackground(color.card)
                }
                .onMove { tasks.move(fromOffsets: $0, toOffset: $1) }
            }
            .environment(\.editMode, .constant(.active))
            .scrollContentBackground(.hidden)
            .challengeJoinChrome(color)
            .navigationTitle("Reorder tasks")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { showsOrder = false } }
            }
        }
    }
}

private struct ChallengeTaskEditor: View {
    let isNew: Bool
    let canRemove: Bool
    let color: ChallengeColor
    let onSave: (ChallengeTask) -> Void
    let onRemove: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.locale) private var locale
    @State private var task: ChallengeTask
    @State private var amount: String
    @State private var detail: String

    init(task: ChallengeTask, isNew: Bool, canRemove: Bool, color: ChallengeColor, onSave: @escaping (ChallengeTask) -> Void, onRemove: @escaping () -> Void) {
        self.isNew = isNew
        self.canRemove = canRemove
        self.color = color
        self.onSave = onSave
        self.onRemove = onRemove
        var task = task
        if let unit = task.unit, !task.kind.units.contains(unit) { task.unit = nil }
        if task.kind.units.isEmpty { task.amount = nil }
        _task = State(initialValue: task)
        _amount = State(initialValue: task.amount?.formatted(.number.grouping(.never).precision(.significantDigits(1...17))) ?? "")
        _detail = State(initialValue: task.detail ?? "")
    }

    private var name: String { ChallengeJoinDraft.trimmed(task.name, limit: ChallengeTask.maxNameLength) }
    private var quantityText: String { amount.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var quantity: Double? {
        guard let value = try? Double(quantityText, format: .number.locale(locale), lenient: false),
              value.isFinite, value > 0 else { return nil }
        return value
    }

    private var kind: Binding<ChallengeTask.Kind> {
        Binding(get: { task.kind }, set: { kind in
            task.kind = kind
            if kind.units.isEmpty || task.unit.map({ !kind.units.contains($0) }) == true {
                task.unit = nil
                amount = ""
            }
        })
    }

    private var amountError: String? {
        guard !quantityText.isEmpty else { return nil }
        if quantity == nil { return "Enter an amount greater than zero." }
        return task.unit == nil ? "Choose a unit for this amount." : nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Type", selection: kind) {
                        ForEach(ChallengeTask.Kind.allCases) { kind in
                            Label(kind.taskTitle, systemImage: kind.symbol).tag(kind)
                        }
                    }
                    .pickerStyle(.menu)
                    TextField("Task name", text: $task.name)
                        .onChange(of: task.name) { _, text in
                            if text.count > ChallengeTask.maxNameLength { task.name = String(text.prefix(ChallengeTask.maxNameLength)) }
                        }
                    TextField("Detail (optional)", text: $detail, axis: .vertical)
                        .onChange(of: detail) { _, text in
                            if text.count > ChallengeJoinDraft.maxDetailLength { detail = String(text.prefix(ChallengeJoinDraft.maxDetailLength)) }
                        }
                } footer: {
                    if task.kind == .other { Text("Check this off by hand.") }
                }
                .listRowBackground(color.card)
                if !task.kind.units.isEmpty {
                    Section {
                        TextField("Amount (optional)", text: $amount)
                            .keyboardType(.decimalPad)
                        Picker("Unit", selection: $task.unit) {
                            Text("None").tag(ChallengeTask.Unit?.none)
                            ForEach(task.kind.units) { unit in
                                Text(unit.rawValue.capitalized).tag(Optional(unit))
                            }
                        }
                    } footer: {
                        if let amountError { Text(amountError).foregroundStyle(color.secondary) }
                    }
                    .listRowBackground(color.card)
                }
                if !isNew {
                    Section {
                        Button("Remove task", role: .destructive, action: onRemove)
                            .disabled(!canRemove)
                            .frame(minHeight: 44)
                    } footer: {
                        if !canRemove { Text("A challenge needs at least one task.") }
                    }
                    .listRowBackground(color.card)
                }
            }
            .scrollContentBackground(.hidden)
            .challengeJoinChrome(color)
            .navigationTitle(isNew ? "Add a task" : "Edit task")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done", action: save)
                        .disabled(name.isEmpty || amountError != nil)
                }
            }
        }
    }

    private func save() {
        guard !name.isEmpty, amountError == nil else { return }
        task.name = name
        task.amount = quantity
        if quantity == nil { task.unit = nil }
        let text = ChallengeJoinDraft.trimmed(detail, limit: ChallengeJoinDraft.maxDetailLength)
        task.detail = text.isEmpty ? nil : text
        onSave(task)
    }
}

extension ChallengeTask.Kind {
    var taskTitle: String {
        switch self {
        case .workout: "Workout"
        case .outdoorWorkout: "Outdoor workout"
        case .walk: "Walk"
        case .water: "Water"
        case .read: "Reading"
        case .eatWell: "Eating well"
        case .noAlcohol: "No alcohol"
        case .photo: "Photo"
        case .sleep: "Sleep"
        case .skincare: "Skincare"
        case .mindful: "Mindfulness"
        case .noSpend: "No spending"
        case .journal: "Journaling"
        case .other: "Something else"
        }
    }

    var units: [ChallengeTask.Unit] {
        switch self {
        case .workout, .outdoorWorkout, .walk, .mindful: [.minutes, .hours]
        case .water: [.gallons, .liters, .ounces]
        case .read: [.pages]
        case .sleep: [.hours, .minutes]
        case .skincare, .eatWell: [.times]
        case .journal: [.minutes, .pages, .times]
        case .noAlcohol, .noSpend, .photo: []
        case .other: ChallengeTask.Unit.allCases
        }
    }
}
