import SwiftUI

/// Sheet picker for the reminder's recurrence rule. v1 shows the four
/// fixed cadences (Daily / Weekly / Monthly / Yearly) plus a "Doesn't
/// repeat" row at the top. Custom-interval ("Every N days") is
/// reserved for a future v1.x — the model decodes it already, the
/// picker just doesn't expose it yet.
///
/// Tap-to-select pattern: tapping a row writes `rule` and dismisses.
/// No explicit Save button — matches `NoteTypePickerSheet` and the
/// other in-editor pickers.
///
/// Spec: §7.1 "Repeat chip" + §3 `repeat_rule jsonb` shape.
struct RepeatPickerSheet: View {
    @Binding var rule: RepeatRule?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    row(label: "Doesn't repeat", isSelected: rule == nil) {
                        rule = nil
                        dismiss()
                    }
                }
                Section {
                    ForEach(RepeatRule.pickerCadences, id: \.self) { cadence in
                        row(label: cadence.displayLabel, isSelected: rule?.hasSameCadence(as: cadence) == true) {
                            rule = cadence
                            dismiss()
                        }
                    }
                }
            }
            .navigationTitle("Repeat")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }

    @ViewBuilder
    private func row(label: String, isSelected: Bool, onTap: @escaping () -> Void) -> some View {
        Button(action: onTap) {
            HStack {
                Text(label)
                    .font(.DS.body)
                    .foregroundStyle(Color.DS.ink)
                Spacer()
                if isSelected {
                    Image(systemName: "checkmark")
                        .foregroundStyle(Color.DS.sageDeep)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

#Preview("Doesn't repeat") {
    StatefulPreviewWrapper(rule: nil) { binding in
        RepeatPickerSheet(rule: binding)
    }
}

#Preview("Yearly") {
    StatefulPreviewWrapper(rule: RepeatRule(kind: .yearly)) { binding in
        RepeatPickerSheet(rule: binding)
    }
}

/// Local helper for previews — gives the binding state without dragging
/// in a project-wide stateful-preview helper.
private struct StatefulPreviewWrapper<Content: View>: View {
    @State var rule: RepeatRule?
    let content: (Binding<RepeatRule?>) -> Content

    init(rule: RepeatRule?, @ViewBuilder content: @escaping (Binding<RepeatRule?>) -> Content) {
        self._rule = State(initialValue: rule)
        self.content = content
    }

    var body: some View {
        content($rule)
    }
}
