import SwiftUI

/// A quiet card on Today around New Year, for someone without a goal. Once
/// dismissed it stays away until the next year.
struct NewYearCard: View {
    let onPick: () -> Void

    @AppStorage("newYearCard.dismissedFor") private var dismissedFor = 0

    /// The year it's about, or `nil` outside 26 December to 14 January.
    static func year(on date: Date, calendar: Calendar = CalendarDay.gregorian) -> Int? {
        let day = CalendarDay(date, calendar: calendar)
        if day.month == 12, day.day >= 26 { return day.year + 1 }
        return day.month == 1 && day.day <= 14 ? day.year : nil
    }

    var body: some View {
        let store = GoalStore.shared, today = TimelineStore.shared.currentDay
        if store.hasLoaded, store.goals.isEmpty, let year = Self.year(on: today), dismissedFor != year {
            HStack(alignment: .top, spacing: 12) {
                Image(systemName: "sparkles")
                    .foregroundStyle(Color.DS.honey)
                    .padding(.top, 13)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(CalendarDay(today).year == year ? "What do you want from this year?" : "What do you want from next year?")
                        .font(.DS.sans(size: 15, weight: .semibold))
                        .foregroundStyle(Color.DS.ink)
                        .padding(.top, 12)
                    Button("Pick a goal", action: onPick)
                        .font(.DS.sans(size: 14, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                }
                Spacer(minLength: 0)
                Button("Dismiss", systemImage: "xmark") {
                    withAnimation(.easeOut(duration: 0.2)) { dismissedFor = year }
                }
                .labelStyle(.iconOnly)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(Color.DS.fg2)
                .buttonStyle(.plain)
                .frame(width: 44, height: 44)
            }
            .padding(.leading, 14)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        }
    }
}
