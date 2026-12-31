import SwiftUI

/// Chooses a note's type: the user's own and the built-in ones. The search
/// box also names a new type.
struct NoteTypePickerSheet: View {
    /// The type the note has. `nil` when starting something new, which
    /// shows the types as things to log.
    let selectedType: NoteType?
    let onSelect: (NoteType) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    @State private var query = ""
    @State private var isCreating = false
    @State private var created: NoteType?

    private var store: NoteTypeStore { .shared }

    var body: some View {
        VStack(spacing: 0) {
            header
            searchField
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    yours
                    if !builtIn.isEmpty { section("Built in") { grid { ForEach(builtIn, content: tile) } } }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 20)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .background(Color.DS.bg1)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .sheet(isPresented: $isCreating, onDismiss: {
            if let created { select(created) }
        }) {
            NoteTypeEditorSheet(name: newName) { created = $0 }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack {
            Text("Note type")
                .font(.DS.sans(size: 19, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
                .accessibilityAddTraits(.isHeader)
            Spacer()
            Button { dismiss() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                    .frame(width: 44, height: 44)
                    .background(Color.DS.bg2, in: .circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("Close")
        }
        .padding(.horizontal, 16)
        .padding(.top, 18)
        .padding(.bottom, 14)
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(Color.DS.fg2)
                .accessibilityHidden(true)
            TextField("Search or name a new type", text: $query)
                .font(.DS.body)
                .submitLabel(.done)
                .onSubmit { if offersNew { isCreating = true } }
            if !query.isEmpty {
                Button { query = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.DS.fg2)
                        .frame(width: 44, height: 44)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Clear")
            }
        }
        .padding(.leading, 16)
        .padding(.trailing, query.isEmpty ? 16 : 4)
        .frame(minHeight: 48)
        .background(Color.DS.bg2, in: .capsule)
        .padding(.horizontal, 16)
    }

    // MARK: - Types

    @ViewBuilder
    private var yours: some View {
        if isSearching {
            if !own.isEmpty { section("Yours") { grid { ForEach(own, content: tile) } } }
            if offersNew {
                newTile("Add “\(newName)”")
            } else if own.isEmpty, builtIn.isEmpty {
                Text(noNewReason)
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
                    .frame(maxWidth: .infinity)
            }
        } else {
            section("Yours") {
                grid {
                    ForEach(own, content: tile)
                    if store.canAdd { newTile("New type") }
                }
            }
        }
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

    private func grid(@ViewBuilder content: () -> some View) -> some View {
        let columns = Array(repeating: GridItem(.flexible(), spacing: 9), count: dynamicTypeSize.isAccessibilitySize ? 1 : 2)
        return LazyVGrid(columns: columns, spacing: 9, content: content)
    }

    private func tile(_ type: NoteType) -> some View {
        let isSelected = type == selectedType
        return Button { select(type) } label: {
            HStack(spacing: 10) {
                NoteTypeIcon(type)
                Text(title(type))
                    .font(.DS.sans(size: 15, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                    .multilineTextAlignment(.leading)
            }
            .modifier(TileSurface(fill: .DS.bg2, ring: isSelected ? type.color : nil))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func newTile(_ title: String) -> some View {
        Button { isCreating = true } label: {
            HStack(spacing: 10) {
                NoteTypeIcon(symbol: "plus", color: .clear, foreground: .DS.sageDeep)
                Text(title)
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.sageDeep)
                    .multilineTextAlignment(.leading)
            }
            .modifier(TileSurface(fill: .DS.sageSoft))
        }
        .buttonStyle(.plain)
    }

    private struct TileSurface: ViewModifier {
        let fill: Color
        var ring: Color?

        func body(content: Content) -> some View {
            content
                .padding(.horizontal, 12)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .background(fill, in: .rect(cornerRadius: 16))
                .overlay { if let ring { RoundedRectangle(cornerRadius: 16).strokeBorder(ring, lineWidth: 2) } }
                .contentShape(.rect(cornerRadius: 16))
        }
    }

    private func select(_ type: NoteType) {
        onSelect(type)
        dismiss()
    }

    // MARK: - Searching

    private var newName: String { CustomNoteType.cleaned(query) }
    private var isSearching: Bool { !newName.isEmpty }
    private var offersNew: Bool { store.canAdd && store.canUse(newName) }

    private var own: [NoteType] { matching(store.noteTypes) }
    private var builtIn: [NoteType] { matching(NoteType.builtIn.filter { $0 != .media }) }

    private func matching(_ types: [NoteType]) -> [NoteType] {
        isSearching ? types.filter { title($0).localizedStandardContains(newName) } : types
    }

    private func title(_ type: NoteType) -> String { selectedType == nil ? type.logTitle : type.title }

    /// Why a name that wasn't found can't become a new type.
    private var noNewReason: String {
        if !store.canAdd { return "You have \(CustomNoteType.limit) types, which is the most you can have." }
        if newName.count > CustomNoteType.maxNameLength { return "Names can have up to \(CustomNoteType.maxNameLength) characters." }
        return "No types match “\(newName)”."
    }
}

#Preview {
    Text("Tap a chip in the editor")
        .sheet(isPresented: .constant(true)) {
            NoteTypePickerSheet(selectedType: .general) { _ in }
        }
}
