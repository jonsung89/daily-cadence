import SwiftUI

struct NoteTimeChip: View {
    @Binding var date: Date

    @State private var isEditing = false

    var body: some View {
        let day = Calendar.current.isDateInToday(date) ? "Today" : date.formatted(date: .abbreviated, time: .omitted)
        let time = date.formatted(date: .omitted, time: .shortened)
        Button {
            isEditing = true
        } label: {
            Label("\(day), \(time)", systemImage: "clock")
                .font(.DS.sans(size: 13, weight: .medium))
                .foregroundStyle(Color.DS.ink)
                .multilineTextAlignment(.leading)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.DS.bg2.opacity(0.75), in: RoundedRectangle(cornerRadius: 18))
                .frame(minHeight: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Note time, \(day), \(time)")
        .sheet(isPresented: $isEditing) {
            NoteTimeSheet(date: $date)
        }
    }
}

private struct NoteTimeSheet: View {
    @Environment(\.dismiss) private var dismiss

    @Binding var date: Date

    var body: some View {
        NavigationStack {
            Form {
                DatePicker("Date", selection: $date, displayedComponents: .date)
                    .datePickerStyle(.compact)
                DatePicker("Time", selection: $date, displayedComponents: .hourAndMinute)
                    .datePickerStyle(.compact)
            }
            .tint(Color.DS.sageDeep)
            .navigationTitle("Note time")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .fontWeight(.semibold)
                        .tint(Color.DS.sageDeep)
                }
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }
}
