import SwiftUI

struct ChallengeFirstDayRow: View {
    @Binding var day: CalendarDay
    let today: CalendarDay
    let color: ChallengeColor
    @State private var showsDates = false
    @State private var selection: Date = .now

    private var latest: CalendarDay { ChallengeJoinDraft.latestStart(from: today) }

    var body: some View {
        Button {
            selection = min(max(day, today), latest).date()
            showsDates = true
        } label: {
            ChallengeJoinRow(
                title: "First day", symbol: "calendar",
                value: day.date().formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day()),
                chevron: true, color: color
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $showsDates) {
            NavigationStack {
                Form {
                    Section {
                        Button("Today") { pick(today) }
                        Button("Next Monday") { pick(ChallengeJoinDraft.nextMonday(after: today)) }
                    }
                    .listRowBackground(color.card)
                    Section {
                        DatePicker("First day", selection: $selection, in: today.date()...latest.date(), displayedComponents: .date)
                    }
                    .listRowBackground(color.card)
                }
                .scrollContentBackground(.hidden)
                .challengeJoinChrome(color)
                .navigationTitle("First day")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { pick(CalendarDay(selection)) } }
                }
            }
        }
    }

    private func pick(_ date: CalendarDay) {
        day = date
        showsDates = false
    }
}

struct ChallengeReminderRow: View {
    @Binding var minutes: Int?
    let color: ChallengeColor
    @State private var isEditing = false
    @State private var lastTime = ChallengeJoinDraft.defaultReminderMinutes

    var body: some View {
        Button {
            lastTime = minutes ?? lastTime
            isEditing = true
        } label: {
            ChallengeJoinRow(
                title: "Evening reminder", symbol: "bell",
                value: minutes.map { ChallengeClock.text($0) } ?? "Off", chevron: true, color: color
            )
        }
        .buttonStyle(.plain)
        .sheet(isPresented: $isEditing) {
            NavigationStack {
                Form {
                    Section {
                        Toggle("Evening reminder", isOn: Binding(
                            get: { minutes != nil },
                            set: { enabled in
                                minutes = enabled ? lastTime : nil
                                if enabled { Task { await ChallengeReminderScheduler.shared.requestPermissionAndRefresh() } }
                            }
                        ))
                        if minutes != nil {
                            DatePicker("Reminder time", selection: time, displayedComponents: .hourAndMinute)
                                .datePickerStyle(.wheel)
                            ChallengeReminderNotice(color: color)
                        }
                    }
                    .listRowBackground(color.card)
                }
                .scrollContentBackground(.hidden)
                .challengeJoinChrome(color)
                .navigationTitle("Evening reminder")
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { isEditing = false } }
                }
            }
        }
        if minutes != nil { ChallengeReminderNotice(color: color) }
    }

    private var time: Binding<Date> {
        Binding(get: { ChallengeClock.date(minutes ?? lastTime) }, set: { value in
            let parts = Calendar.current.dateComponents([.hour, .minute], from: value)
            lastTime = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
            minutes = lastTime
        })
    }
}

struct ChallengeReminderNotice: View {
    let color: ChallengeColor

    var body: some View {
        if ChallengeReminderScheduler.shared.notificationsAreOff {
            Button {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            } label: {
                ChallengeJoinRow(title: "Notifications are off for DailyCadence.", symbol: "bell.slash",
                                 value: "Open Settings", chevron: true, color: color)
            }
            .buttonStyle(.plain)
        }
    }
}

struct ChallengeDayEndPicker: View {
    @Binding var minutes: Int
    let color: ChallengeColor

    var body: some View {
        Menu {
            Picker("My day ends", selection: $minutes) {
                ForEach(choices, id: \.self) { time in
                    Text(ChallengeClock.text(time, namesMidnight: true)).tag(time)
                }
            }
        } label: {
            ChallengeJoinRow(
                title: "My day ends", symbol: "moon",
                value: ChallengeClock.text(minutes, namesMidnight: true), chevron: true, color: color
            )
        }
        .accessibilityLabel("My day ends")
        .accessibilityValue(ChallengeClock.text(minutes, namesMidnight: true))
    }

    private var choices: [Int] {
        let times = Array(stride(from: 0, through: 4 * 60, by: 15))
        return times.contains(minutes) || !(0...240).contains(minutes) ? times : (times + [minutes]).sorted()
    }
}

private enum ChallengeClock {
    static func text(_ minutes: Int, namesMidnight: Bool = false) -> String {
        if minutes == 0, namesMidnight { return "Midnight" }
        return date(minutes).formatted(date: .omitted, time: .shortened)
    }

    static func date(_ minutes: Int) -> Date {
        let calendar = Calendar.current
        let start = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 14 * 86_400))
        return calendar.date(byAdding: .minute, value: minutes, to: start) ?? start
    }
}
