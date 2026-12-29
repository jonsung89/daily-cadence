import SwiftUI

/// When the workout was, on one line: "7:02 – 7:54 AM · 52 min".
struct WorkoutTimeChip: View {
    @Binding var start: Date
    @Binding var seconds: Int?

    @State private var isEditing = false

    private var hasEnd: Bool { (seconds ?? 0) > 0 }

    var body: some View {
        Button {
            isEditing = true
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "clock")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Color.DS.sageDeep)
                Text(WorkoutTime.label(start: start, seconds: seconds) + (hasEnd ? "" : ", add end"))
                    .font(.DS.sans(size: 14, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                    .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 13)
            .padding(.vertical, 6)
            .frame(minHeight: 36)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color.DS.bg2.opacity(0.7)))
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Changes the start and end")
        .sheet(isPresented: $isEditing) {
            WorkoutTimeSheet(start: $start, seconds: $seconds)
        }
    }
}

/// Start and end of a workout. Moving the start moves the end with it, as in
/// Calendar.
struct WorkoutTimeSheet: View {
    @Binding var start: Date
    @Binding var seconds: Int?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var end: Date { start.addingTimeInterval(TimeInterval(seconds ?? 0)) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("Starts", selection: $start)
                    if seconds != nil {
                        DatePicker("Ends", selection: Binding(
                            get: { end },
                            set: { seconds = WorkoutTime.seconds(from: start, toClockTimeOf: $0) }
                        ), displayedComponents: .hourAndMinute)
                    } else {
                        Button("Add end time") {
                            withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { seconds = WorkoutTime.suggestedSeconds(start: start) }
                        }
                    }
                } footer: {
                    if let seconds, seconds > 0 {
                        Text(WorkoutTime.length(seconds)
                             + (Calendar.current.isDate(start, inSameDayAs: end) ? "" : ", ends the next day"))
                    }
                }
                Section("Or pick a length") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(WorkoutDuration.presetsMinutes, id: \.self) { minutes in
                                lengthButton(minutes * 60)
                            }
                        }
                    }
                }
                if seconds != nil {
                    Button("Remove end time", role: .destructive) {
                        withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { seconds = nil }
                    }
                }
            }
            .tint(Color.DS.sageDeep)
            .navigationTitle("Workout time")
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

    @ViewBuilder
    private func lengthButton(_ length: Int) -> some View {
        let button = Button(WorkoutTime.length(length)) { withAnimation(reduceMotion ? nil : .snappy(duration: 0.2)) { seconds = length } }
            .controlSize(.regular)
            .frame(minHeight: 44)
        if seconds == length {
            button.buttonStyle(.borderedProminent).accessibilityAddTraits(.isSelected)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}
