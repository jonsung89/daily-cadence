import SwiftUI

struct SleepNoteSection: View {
    @Binding var details: NoteDetails
    @Binding var wake: Date

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var bed: Date {
        wake.addingTimeInterval(-TimeInterval(details.sleepMinutes ?? 480) * 60)
    }

    /// The night Apple Health has for this morning, unless it's already in.
    private var recordedNight: HealthNight? {
        let night = HealthStore.shared.week.first { Calendar.current.isDate($0.day, inSameDayAs: wake) }?.night
        return night?.minutes == details.sleepMinutes ? nil : night
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let night = recordedNight {
                Button {
                    withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) {
                        wake = night.wokeUp
                        details.sleepMinutes = night.minutes
                    }
                } label: {
                    Label("Use \(NoteDetails.length(night.minutes)) from Apple Health", systemImage: "heart.fill")
                        .font(.DS.sans(size: 14, weight: .semibold))
                }
                .buttonStyle(.bordered)
                .buttonBorderShape(.capsule)
                .frame(minHeight: 44)
                .accessibilityHint("Fills in when you slept")
                .transition(.opacity)
            }

            DatePicker(
                "Went to bed",
                selection: Binding(get: { bed }, set: { updateBed($0) }),
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.compact)
            .frame(minHeight: 44)

            DatePicker(
                "Woke up",
                selection: Binding(get: { wake }, set: { updateWake($0) }),
                displayedComponents: .hourAndMinute
            )
            .datePickerStyle(.compact)
            .frame(minHeight: 44)

            if let minutes = details.sleepMinutes {
                Text(NoteDetails.length(minutes))
                    .font(.DS.sans(size: 18, weight: .semibold))
                    .accessibilityLabel(Text(Duration.seconds(Double(minutes) * 60).formatted(
                        .units(allowed: [.hours, .minutes], width: .wide)
                    )))
                    .contentTransition(.numericText())
            } else {
                Text("Set either time to record how long you slept.")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.ink.opacity(0.7))
            }

            Text("Sleep quality")
                .font(.DS.sans(size: 15, weight: .semibold))
                .padding(.top, 8)
                .accessibilityAddTraits(.isHeader)
            FlowLayout(spacing: 6, rowSpacing: 0, alignment: .leading) {
                ForEach(NoteDetails.SleepQuality.allCases) { quality in
                    EditorChoiceChip(quality.title, isSelected: details.sleepQuality == quality, tint: NoteType.sleep.color) {
                        details.sleepQuality = details.sleepQuality == quality ? nil : quality
                    }
                }
            }
        }
        .font(.DS.body)
        .foregroundStyle(Color.DS.ink)
        .tint(Color.DS.sageDeep)
        .task {
            guard HealthStore.shared.connection == nil else { return }
            await HealthStore.shared.refreshConnection()
            await HealthStore.shared.refresh()
        }
    }

    private func updateBed(_ selected: Date) {
        let currentWake = wake
        setLength(bedClock: selected, wake: currentWake)
        // Keep the displayed wake time with the measured interval.
        if details.sleepMinutes != nil { wake = currentWake }
    }

    private func updateWake(_ selected: Date) {
        let previousBed = bed
        let newWake = NoteEditorScreen.combine(day: wake, timeOfDay: selected)
        wake = newWake
        setLength(bedClock: previousBed, wake: newWake)
    }

    private func setLength(bedClock: Date, wake: Date) {
        let calendar = Calendar.current
        let clock = calendar.dateComponents([.hour, .minute], from: bedClock)
        let wakeMinute = calendar.dateInterval(of: .minute, for: wake)?.start ?? wake
        guard clock != calendar.dateComponents([.hour, .minute], from: wake),
              let previousBed = calendar.nextDate(
                after: wakeMinute, matching: clock, matchingPolicy: .nextTime, direction: .backward
              ) else {
            details.sleepMinutes = nil
            return
        }
        let minutes = Int(wakeMinute.timeIntervalSince(previousBed) / 60)
        details.sleepMinutes = minutes > 0 ? minutes : nil
    }
}
