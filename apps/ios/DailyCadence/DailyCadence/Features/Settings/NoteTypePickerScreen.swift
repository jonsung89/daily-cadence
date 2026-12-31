import SwiftUI

/// Settings → Note types: the user's own types, to add, change and remove,
/// and the colors of the built-in ones.
struct NoteTypePickerScreen: View {
    @State private var editing: CustomNoteType?
    @State private var isAdding = false

    private var store: NoteTypeStore { .shared }
    private var styles: NoteTypeStyleStore { .shared }

    var body: some View {
        List {
            Section {
                ForEach(store.types) { type in
                    Button { editing = type } label: {
                        row(for: type.noteType) {
                            Image(systemName: "chevron.right")
                                .font(.footnote.weight(.semibold))
                                .foregroundStyle(Color.DS.fg2)
                                .accessibilityHidden(true)
                        }
                    }
                    .accessibilityHint("Changes or removes this type")
                }
                if store.canAdd {
                    Button { isAdding = true } label: {
                        HStack(spacing: 13) {
                            NoteTypeIcon(symbol: "plus", color: .DS.sageSoft, foreground: .DS.sageDeep, side: 34)
                            Text("Add a type")
                                .font(.DS.body.weight(.semibold))
                                .foregroundStyle(Color.DS.sageDeep)
                        }
                    }
                }
            } header: {
                header("Yours")
            } footer: {
                footer(store.canAdd
                    ? "If you remove a type, its notes move to General. Nothing is deleted."
                    : "You have \(CustomNoteType.limit) types, which is the most you can have.")
            }
            .listRowBackground(Color.DS.bg2)

            Section {
                ForEach(NoteType.builtIn) { type in
                    NavigationLink {
                        TextColorPickerScreen(selectedColorId: color(of: type), title: "\(type.title) color")
                    } label: {
                        row(for: type) {
                            if let swatch = styles.swatch(for: type) {
                                Text(swatch.name)
                                    .font(.DS.small)
                                    .foregroundStyle(Color.DS.fg2)
                            }
                        }
                    }
                }
            } header: {
                header("Built in")
            } footer: {
                footer("You can change the color of these.")
            }
            .listRowBackground(Color.DS.bg2)

            Section {
                Button("Reset built-in colors", role: .destructive) { styles.resetAll() }
                    .disabled(styles.overrides.isEmpty)
            }
            .listRowBackground(Color.DS.bg2)
        }
        .listStyle(.insetGrouped)
        .scrollContentBackground(.hidden)
        .background(Color.DS.bg1)
        .navigationTitle("Note types")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            // They may have been changed on another device.
            if let userId = AuthStore.shared.currentUserId { await store.load(userId: userId) }
        }
        .sheet(item: $editing) { NoteTypeEditorSheet(editing: $0) }
        .sheet(isPresented: $isAdding) { NoteTypeEditorSheet() }
    }

    private func row(for type: NoteType, @ViewBuilder trailing: () -> some View) -> some View {
        HStack(spacing: 13) {
            NoteTypeIcon(type, side: 34)
            Text(type.title)
                .font(.DS.body)
                .foregroundStyle(Color.DS.ink)
            Spacer(minLength: 8)
            trailing()
        }
        .contentShape(.rect)
    }

    private func header(_ title: String) -> some View {
        Text(title)
            .font(.DS.sans(size: 15, weight: .semibold))
            .foregroundStyle(Color.DS.fg2)
            .textCase(nil)
    }

    private func footer(_ text: String) -> some View {
        Text(text)
            .font(.DS.small)
            .foregroundStyle(Color.DS.fg2)
    }

    private func color(of type: NoteType) -> Binding<String?> {
        Binding(get: { styles.overrides[type.rawValue] }, set: { styles.setSwatchId($0, for: type) })
    }
}

#Preview("Light") {
    NavigationStack { NoteTypePickerScreen() }
}

#Preview("Dark") {
    NavigationStack { NoteTypePickerScreen() }
        .preferredColorScheme(.dark)
}
