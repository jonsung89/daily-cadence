import SwiftUI

struct ChecklistSection: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var feedback = 0
    @State private var fields = ChecklistField.Registry()

    let draft: NoteDraftStore

    private var items: [NoteDetails.ChecklistItem] { draft.details.checklist ?? [] }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items) { item in
                row(item)
            }
            Button {
                draft.addChecklistItem()
            } label: {
                Text("Add item")
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.fg2)
                    .frame(minHeight: 44)
                    .padding(.horizontal, 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .sensoryFeedback(.selection, trigger: feedback)
    }

    private func row(_ item: NoteDetails.ChecklistItem) -> some View {
        HStack(spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) {
                    updateItem(item.id) { $0.isDone.toggle() }
                }
                feedback += 1
            } label: {
                Image(systemName: item.isDone ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 19))
                    .foregroundStyle(item.isDone ? Color.DS.sageDeep : Color.DS.fg2)
                    .frame(width: 44, height: 44)
                    .contentShape(Rectangle())
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.text.isEmpty ? "Checklist item" : item.text)
            .accessibilityValue(item.isDone ? "Checked" : "Unchecked")
            .accessibilityHint(item.isDone ? "Mark incomplete" : "Mark complete")
            .contextMenu { itemActions(item) }

            ChecklistField(
                id: item.id,
                registry: fields,
                text: item.text,
                isDone: item.isDone,
                startsEditing: draft.itemToFocus == item.id,
                onChange: { text in updateItem(item.id) { $0.text = text } },
                onReturn: { submit(item.id) },
                onPasteLines: { insertLines($0, startingAt: item.id) },
                onDeleteEmpty: { removeFromKeyboard(item.id) }
            )
            .background(alignment: .leading) {
                if item.text.isEmpty {
                    Text("Item")
                        .font(.DS.body)
                        .foregroundStyle(Color.DS.ink.opacity(0.4))
                        .accessibilityHidden(true)
                }
            }
            .frame(minHeight: 44)

            if item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    remove(item.id)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.DS.fg2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Remove empty item")
            }
        }
    }

    @ViewBuilder
    private func itemActions(_ item: NoteDetails.ChecklistItem) -> some View {
        let checklist = items
        if let index = checklist.firstIndex(where: { $0.id == item.id }) {
            if index > 0 {
                Button("Move up", systemImage: "arrow.up") {
                    draft.moveChecklistItem(id: item.id, before: checklist[index - 1].id)
                }
            }
            if index + 1 < checklist.count {
                Button("Move down", systemImage: "arrow.down") {
                    draft.moveChecklistItem(id: checklist[index + 1].id, before: item.id)
                }
            }
        }
        Button("Remove item", systemImage: "trash", role: .destructive) { remove(item.id) }
    }

    private func updateItem(_ id: UUID, _ update: (inout NoteDetails.ChecklistItem) -> Void) {
        guard var checklist = draft.details.checklist,
              let index = checklist.firstIndex(where: { $0.id == id }) else { return }
        update(&checklist[index])
        draft.details.checklist = checklist
    }

    private func insertLines(_ lines: [String], startingAt id: UUID) {
        updateItem(id) { $0.text = lines[0] }
        var previous = id
        for line in lines.dropFirst() {
            previous = draft.addChecklistItem(after: previous)
            updateItem(previous) { $0.text = line }
        }
    }

    /// Return adds the next item. In an empty one it ends the list.
    private func submit(_ id: UUID) {
        guard let item = items.first(where: { $0.id == id }) else { return }
        if item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            remove(id)
        } else {
            draft.addChecklistItem(after: id)
        }
    }

    /// Backspace in an empty item goes back to the one above it.
    private func removeFromKeyboard(_ id: UUID) {
        guard let index = items.firstIndex(where: { $0.id == id }) else { return }
        let previous = index > 0 ? items[index - 1].id : nil
        remove(id)
        if let previous { fields.focus(previous) }
    }

    private func remove(_ id: UUID) {
        draft.removeChecklistItem(id: id)
    }
}
