import SwiftUI

struct MealNoteSection: View {
    @Binding var meal: NoteDetails.Meal?
    let onAddPhoto: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
                ForEach(NoteDetails.Meal.allCases) { kind in
                    EditorChoiceChip(kind.title, isSelected: meal == kind, tint: NoteType.meal.color) {
                        meal = meal == kind ? nil : kind
                    }
                }
            }
            Button(action: onAddPhoto) {
                Label("Add photo", systemImage: "photo.badge.plus")
                    .font(.DS.label)
                    .foregroundStyle(Color.DS.ink)
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .background(Color.DS.bg2.opacity(0.8), in: RoundedRectangle(cornerRadius: 12))
            }
            .buttonStyle(.plain)
        }
    }
}
