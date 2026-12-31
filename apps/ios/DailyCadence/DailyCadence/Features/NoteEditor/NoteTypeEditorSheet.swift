import SwiftUI

/// Makes a note type, or changes one of the user's own.
struct NoteTypeEditorSheet: View {
    private let editing: CustomNoteType?
    private let onSave: (NoteType) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var name: String
    @State private var icon: String
    @State private var colorHex: String
    @State private var isRemoving = false
    @FocusState private var isNaming: Bool

    /// A new type, starting with what was typed in the search box.
    init(name: String = "", onSave: @escaping (NoteType) -> Void = { _ in }) {
        editing = nil
        self.onSave = onSave
        _name = State(initialValue: String(name.prefix(CustomNoteType.maxNameLength)))
        _icon = State(initialValue: CustomNoteType.icons[0].symbol)
        // The first color that isn't used yet.
        let used = Set(NoteTypeStore.shared.types.map(\.colorHex))
        let color = CustomNoteType.colors.first { !used.contains($0.light) } ?? CustomNoteType.colors[0]
        _colorHex = State(initialValue: color.light)
    }

    init(editing type: CustomNoteType) {
        editing = type
        onSave = { _ in }
        _name = State(initialValue: type.name)
        _icon = State(initialValue: type.icon)
        _colorHex = State(initialValue: type.colorHex)
    }

    private var color: Color { CustomNoteType.color(hex: colorHex) }
    private var cleanName: String { CustomNoteType.cleaned(name) }
    private var canSave: Bool { NoteTypeStore.shared.canUse(name, for: editing?.id) }
    private var isTaken: Bool { NoteTypeStore.shared.isTaken(cleanName, except: editing?.id) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    preview
                    section("Name") { nameField }
                    section("Icon") { icons }
                    section("Color") { colors }
                    if editing != nil { removeButton }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .background(Color.DS.bg1)
            .navigationTitle(editing == nil ? "New type" : "Edit type")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: save) {
                        Text(editing == nil ? "Add" : "Save").foregroundStyle(canSave ? Color.DS.fgOnAccent : Color.DS.fg2)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!canSave)
                }
            }
        }
        .tint(Color.DS.sageDeep)
        .onAppear { if editing == nil, name.isEmpty { isNaming = true } }
        .sensoryFeedback(.selection, trigger: icon)
        .sensoryFeedback(.selection, trigger: colorHex)
        .alert("Remove \(editing?.name ?? "this type")?", isPresented: $isRemoving) {
            Button("Remove type", role: .destructive) {
                if let editing { NoteTypeStore.shared.remove(editing.id) }
                dismiss()
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Its notes move to General. No notes are deleted.")
        }
    }

    private func save() {
        if var type = editing {
            (type.name, type.icon, type.colorHex) = (name, icon, colorHex)
            NoteTypeStore.shared.update(type)
        } else if let type = NoteTypeStore.shared.add(name: name, icon: icon, colorHex: colorHex) {
            onSave(type.noteType)
        }
        dismiss()
    }

    // MARK: - Parts

    private var preview: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 8) {
                Circle().fill(color).frame(width: 9, height: 9)
                Text(cleanName.isEmpty ? "Your new type" : cleanName)
                    .font(.DS.sans(size: 14, weight: .semibold))
                    .foregroundStyle(color)
            }
            Text("A note with this type")
                .font(.DS.sans(size: 18, weight: .semibold))
            Text("Its card will look like this.")
                .font(.DS.sans(size: 15))
        }
        .foregroundStyle(Color.DS.ink)
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            color.tintedCardSurface(opacity: 0.13, colorScheme: colorScheme), in: .rect(cornerRadius: 20)
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Preview")
        .accessibilityValue(cleanName)
    }

    private func section(_ title: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.fg2)
                .padding(.horizontal, 6)
                .accessibilityAddTraits(.isHeader)
            content()
        }
    }

    private var nameField: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Garden, guitar, family", text: $name)
                .font(.DS.sans(size: 17))
                .focused($isNaming)
                .submitLabel(.done)
                .padding(.horizontal, 17)
                .frame(minHeight: 54)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 18))
                .accessibilityLabel("Name")
                .onChange(of: name) { _, new in
                    if new.count > CustomNoteType.maxNameLength { name = String(new.prefix(CustomNoteType.maxNameLength)) }
                }
            if isTaken {
                Text("There's already a type with this name.")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.alert)
                    .padding(.horizontal, 6)
            }
        }
    }

    private var icons: some View {
        choices {
            ForEach(CustomNoteType.icons) { option in
                let isSelected = icon == option.symbol
                Button { icon = option.symbol } label: {
                    Image(systemName: option.symbol)
                        .font(.system(size: 19))
                        .foregroundStyle(isSelected ? Color.DS.fgOnAccent : Color.DS.ink)
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .background(isSelected ? color : .clear, in: .rect(cornerRadius: 14))
                        .contentShape(.rect)
                }
                .accessibilityLabel(option.label)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private var colors: some View {
        choices {
            ForEach(CustomNoteType.colors) { option in
                let isSelected = colorHex.caseInsensitiveCompare(option.light) == .orderedSame
                Button { colorHex = option.light } label: {
                    Circle().fill(option.color())
                        .frame(width: 32, height: 32)
                        .padding(5)
                        .overlay { if isSelected { Circle().strokeBorder(option.color(), lineWidth: 2.5) } }
                        .frame(maxWidth: .infinity, minHeight: 46)
                        .contentShape(.rect)
                }
                .accessibilityLabel(option.name)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    private func choices(@ViewBuilder content: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6, content: content)
            .buttonStyle(.plain)
            .padding(12)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 20))
    }

    private var removeButton: some View {
        Button("Remove type", role: .destructive) { isRemoving = true }
            .font(.DS.sans(size: 16, weight: .medium))
            .foregroundStyle(Color.DS.alert)
            .frame(maxWidth: .infinity, minHeight: 52)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 18))
            .buttonStyle(.plain)
    }
}

#Preview { NoteTypeEditorSheet(name: "Garden") }
