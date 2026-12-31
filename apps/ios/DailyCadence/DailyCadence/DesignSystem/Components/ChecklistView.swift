import SwiftUI

struct ChecklistView: View {
    let noteId: UUID
    let items: [NoteDetails.ChecklistItem]
    let maxRows: Int
    var foreground: CardForeground = .standard
    var isInteractive = true

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(items.prefix(maxRows)) { item in
                ChecklistCardRow(noteId: noteId, item: item, foreground: foreground,
                                 isInteractive: isInteractive)
            }
            if items.count > maxRows {
                Text("+\(items.count - maxRows) more")
                    .font(.DS.small)
                    .foregroundStyle(foreground.secondary)
                    .accessibilityLabel("\(items.count - maxRows) more checklist items")
            }
        }
    }
}

private struct ChecklistCardRow: View {
    let noteId: UUID
    let item: NoteDetails.ChecklistItem
    let foreground: CardForeground
    let isInteractive: Bool

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ScaledMetric(relativeTo: .subheadline) private var boxSize: CGFloat = 18
    @State private var feedback = 0

    var body: some View {
        if isInteractive {
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.22)) {
                    TimelineStore.shared.toggleChecklistItem(noteId: noteId, itemId: item.id)
                    feedback += 1
                }
            } label: {
                label
            }
            .buttonStyle(.plain)
            .accessibilityLabel(item.text)
            .accessibilityValue(item.isDone ? "Done" : "Not done")
            .sensoryFeedback(.impact(weight: .light), trigger: feedback)
        } else {
            label
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(item.text)
                .accessibilityValue(item.isDone ? "Done" : "Not done")
        }
    }

    private var label: some View {
        HStack(spacing: 8) {
            CheckboxMark(isChecked: item.isDone, size: boxSize, edge: foreground.secondary)
                .accessibilityHidden(true)
            Text(item.text)
                .opacity(item.isDone ? 0 : 1)
                .overlay(alignment: .leading) {
                    Text(item.text)
                        .strikethrough()
                        .opacity(item.isDone ? 1 : 0)
                        .accessibilityHidden(true)
                }
                .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: item.isDone)
        }
        .font(.DS.small)
        .foregroundStyle(foreground.secondary)
        .frame(maxWidth: .infinity, minHeight: isInteractive ? 38 : nil, alignment: .leading)
        .contentShape(Rectangle())
    }
}
