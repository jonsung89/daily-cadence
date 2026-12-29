import SwiftUI

struct EditorChoiceChip: View {
    let title: String
    let isSelected: Bool
    let tint: Color
    let action: () -> Void

    init(_ title: String, isSelected: Bool = false, tint: Color = .DS.sageDeep, action: @escaping () -> Void) {
        self.title = title
        self.isSelected = isSelected
        self.tint = tint
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.DS.label)
                .foregroundStyle(Color.DS.ink)
                .padding(.horizontal, 12)
                .padding(.vertical, 7)
                .background(isSelected ? tint.opacity(0.28) : Color.DS.bg2.opacity(0.8), in: Capsule())
                .overlay {
                    if isSelected { Capsule().strokeBorder(tint, lineWidth: 1) }
                }
                .frame(minWidth: 44, minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
