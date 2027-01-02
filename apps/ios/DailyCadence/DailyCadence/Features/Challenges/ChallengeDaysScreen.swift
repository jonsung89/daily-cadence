import SwiftUI

struct ChallengeDaysScreen: View {
    let challengeId: UUID

    var body: some View {
        ChallengePage(id: challengeId) { challenge, today in
            ChallengeDays(challenge: challenge, today: today)
        }
    }
}

private enum DaysStyle: String, CaseIterable {
    case calendar, notes, hearts

    @ViewBuilder var icon: some View {
        switch self {
        case .calendar: Image(systemName: "calendar")
        case .hearts: Image(systemName: "heart")
        case .notes:
            Path { path in
                path.addLines([CGPoint(x: 1, y: 1), CGPoint(x: 16, y: 1), CGPoint(x: 16, y: 12),
                               CGPoint(x: 10, y: 18), CGPoint(x: 1, y: 18)])
                path.closeSubpath()
                path.move(to: CGPoint(x: 16, y: 12))
                path.addLine(to: CGPoint(x: 10, y: 12))
                path.addLine(to: CGPoint(x: 10, y: 18))
            }
            .stroke(style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
            .frame(width: 17, height: 19)
        }
    }

    var name: String { self == .notes ? "Sticky notes" : rawValue.capitalized }
}

private struct ChallengeDays: View {
    let challenge: Challenge
    let today: CalendarDay
    @AppStorage("challengeDaysStyle") private var style = DaysStyle.calendar
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.challengeNavigator) private var navigator
    @State private var selection: CalendarDay?
    @State private var openedDay: CalendarDay?

    private var store: ChallengeStore { .shared }
    private var color: ChallengeColor { challenge.color }
    private var focus: CalendarDay { challenge.displayDay(today: today) }
    private var selected: CalendarDay {
        if let selection, challenge.contains(selection) { return selection }
        return focus
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            ScrollViewReader { reader in
                ScrollView {
                    VStack(spacing: 18) {
                        ChallengeProgressCard(progress: store.progress(challenge), color: color)
                            .padding(.horizontal, 14)
                        if style == .calendar {
                            calendar
                        } else {
                            wall
                        }
                    }
                    .padding(.horizontal, 6)
                    .padding(.bottom, 12)
                }
                .safeAreaInset(edge: .bottom) { selectionBar.padding(.horizontal, 16).padding(.bottom, 6) }
                .onChange(of: style, initial: true) { _, _ in scroll(to: selected, reader: reader) }
                .onChange(of: focus) { _, day in
                    if selection == nil { scroll(to: day, reader: reader) }
                }
            }
        }
        .frame(maxWidth: 660)
        .frame(maxWidth: .infinity)
        .navigationDestination(item: $openedDay) { day in
            ChallengeDayScreen(challengeId: challenge.id, selectedDay: day)
        }
    }

    private func scroll(to day: CalendarDay, reader: ScrollViewProxy) {
        // With no anchor the scroll view moves only as far as it needs to.
        if style == .calendar {
            reader.scrollTo(day)
        } else {
            reader.scrollTo(challenge.number(of: day))
        }
    }

    private var header: some View {
        let layout = typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout())
        return layout {
            Text(challenge.lengthText).font(.DS.serif(size: 33, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            HStack(spacing: 0) {
                ForEach(DaysStyle.allCases, id: \.self) { option in
                    Button { style = option } label: {
                        option.icon
                            .font(.system(size: 17))
                            .foregroundStyle(style == option ? color.accent : color.ink)
                            .frame(width: 46, height: 44)
                            .background(style == option ? color.card : .clear, in: Capsule())
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(option.name)
                    .accessibilityAddTraits(style == option ? .isSelected : [])
                }
            }
            .padding(2)
            .background(color.tint, in: Capsule())
        }
        .padding(.horizontal, 20).padding(.bottom, 14)
    }

    private var selectionBar: some View {
        let day = store.day(challenge.id, on: selected)
        let done = day.doneCount(of: challenge)
        return VStack(spacing: 12) {
            Button {
                if selected == focus && !challenge.isPast(today: today) { navigator.open(.day(challenge.id)) }
                else { openedDay = selected }
            } label: {
                HStack(spacing: 12) {
                    if !typeSize.isAccessibilitySize {
                        ChallengeRing(done: done, total: challenge.tasks(on: day.day).count, color: color, size: 44, line: 6) { EmptyView() }
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("Day \(challenge.number(of: selected))").font(.DS.sans(size: 15, weight: .bold))
                        Text("\(done) of \(challenge.tasks(on: day.day).count) done")
                            .font(.DS.sans(size: 13)).foregroundStyle(color.secondary)
                    }
                    .multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: "chevron.right").font(.system(size: 15))
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint("Open this day")
            if style == .notes && challenge.canCheck(selected, today: today) && day.isComplete(for: challenge) {
                ChallengeMarkPicker(challenge: challenge, day: day)
            }
        }
        .padding(14)
        .background(color.card, in: .rect(cornerRadius: 20))
        .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
    }

    private var calendar: some View {
        let calendar = Calendar.autoupdatingCurrent
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        // Keep every month reachable by scrollTo. The grids still create cells lazily.
        return VStack(alignment: .leading, spacing: 20) {
            ForEach(ChallengeMonth.months(of: challenge, firstWeekday: calendar.firstWeekday), id: \.id.string) { month in
                VStack(alignment: .leading, spacing: 8) {
                    Text(month.id.date().formatted(.dateTime.month(.wide)))
                        .font(.DS.serif(size: 21, weight: .bold))
                        .padding(.leading, 14)
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 7), spacing: 7) {
                        ForEach(0..<7, id: \.self) { index in
                            Text(symbols[(calendar.firstWeekday - 1 + index) % 7])
                                .font(.DS.sans(size: 12)).foregroundStyle(color.secondary)
                                .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                                .accessibilityHidden(true)
                        }
                        ForEach(0..<month.leading, id: \.self) { _ in Color.clear.frame(height: 44) }
                        ForEach(month.days, id: \.self) { day in
                            if challenge.contains(day) {
                                dayButton(day, style: .calendar).id(day)
                            } else {
                                Text("\(day.day)").font(.DS.sans(size: 15)).foregroundStyle(color.secondary.opacity(0.65))
                                    .frame(height: 44)
                                    .dynamicTypeSize(...DynamicTypeSize.xLarge)
                                    .accessibilityHidden(true)
                            }
                        }
                    }
                    .padding(.horizontal, 6)
                }
            }
        }
    }

    private var wall: some View {
        let side: CGFloat = style == .notes ? 50 : 44
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: side), spacing: 0)], spacing: style == .notes ? 9 : 4) {
            ForEach(1...challenge.length, id: \.self) { index in
                let day = challenge.day(numbered: index)
                dayButton(day, style: style)
            }
        }
        .padding(.horizontal, 10)
    }

    private func dayButton(_ date: CalendarDay, style: DaysStyle) -> some View {
        let day = store.day(challenge.id, on: date)
        let number = challenge.number(of: date), done = day.doneCount(of: challenge)
        let complete = day.isComplete(for: challenge), isSelected = selected == date
        return Button { selection = date } label: {
            Group {
                switch style {
                case .calendar:
                    ChallengeArc(done: done, total: challenge.tasks(on: day.day).count, size: 43, line: 4.5, color: color)
                        .background(isSelected ? color.card : complete ? color.tint : .clear, in: Circle())
                        .shadow(color: .black.opacity(isSelected ? 0.16 : 0), radius: 5, y: 3)
                        .overlay {
                            Text("\(date.day)").font(.DS.sans(size: 15, weight: date == today ? .bold : .medium))
                        }
                case .notes:
                    StickyNote(number: number, color: color, mark: complete ? day.mark : nil, drawsMark: isSelected)
                case .hearts:
                    Image(systemName: "heart.fill").resizable().scaledToFit()
                        .foregroundStyle(complete ? color.accent : color.tint)
                        .overlay {
                            if !complete && done > 0 {
                                Image(systemName: "heart.fill").resizable().scaledToFit().foregroundStyle(color.accent.opacity(0.45))
                            }
                        }
                        .frame(width: 38, height: 38)
                        .overlay {
                            Text("\(number)").font(.DS.sans(size: number > 99 ? 11 : 13, weight: .semibold))
                                .foregroundStyle(complete ? color.onAccent : color.ink).offset(y: -1)
                        }
                }
            }
            .dynamicTypeSize(.large)
            .frame(maxWidth: .infinity, minHeight: 44)
            .overlay {
                if isSelected && style != .calendar {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(color.accent, lineWidth: 2).frame(width: 44, height: 44)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Day \(number), \(date.date().formatted(.dateTime.month(.wide).day())), \(done) of \(challenge.tasks(on: day.day).count) done")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The days of a Gregorian month under the reader's weekday headings.
struct ChallengeMonth {
    let id: CalendarDay
    let leading: Int
    let offsets: Range<Int>

    var days: [CalendarDay] { offsets.map { id.adding($0) } }

    static func months(of challenge: Challenge, firstWeekday: Int) -> [Self] {
        let calendar = CalendarDay.gregorian
        var result: [Self] = []
        var start = challenge.startsOn.monthStart
        while start <= challenge.endsOn {
            let date = start.date()
            let weekday = calendar.component(.weekday, from: date)
            let count = calendar.range(of: .day, in: .month, for: date)?.count ?? 31
            let leading = (weekday - firstWeekday + 7) % 7
            let first = max(start, challenge.startsOn).day - 1
            let last = start == challenge.endsOn.monthStart ? challenge.endsOn.day - 1 : count - 1
            // Round out to whole weeks, stopping at either edge of this month.
            let lower = max(0, first - (leading + first) % 7)
            let upper = min(count, last + 7 - (leading + last) % 7)
            result.append(Self(id: start, leading: lower == 0 ? leading : 0, offsets: lower..<upper))
            start = start.adding(count)
        }
        return result
    }
}

private struct ChallengeProgressCard: View {
    let progress: ChallengeProgress
    let color: ChallengeColor
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        let layout = typeSize >= .xxLarge ? AnyLayout(VStackLayout(spacing: 14)) : AnyLayout(HStackLayout(spacing: 18))
        return layout {
            ChallengeArc(done: progress.daysDone, total: progress.length, size: 112, line: 11, color: color)
                .overlay {
                    VStack(spacing: 0) {
                        Text("\(progress.daysDone)").font(.DS.serif(size: 34, weight: .bold))
                        Text("of \(progress.length)").font(.DS.serif(size: 15, weight: .semibold)).challengeSlant()
                    }
                    .dynamicTypeSize(...DynamicTypeSize.large)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(progress.daysDone) of \(progress.length) days done")
            VStack(alignment: .leading, spacing: 0) {
                line("flame", progress.streakText, highlight: String(progress.streak))
                line("calendar", progress.remainingText, highlight: String(progress.daysToGo))
                let date = progress.lastDay.date().formatted(.dateTime.month(.abbreviated).day())
                line("flag", "\(date) last day", highlight: date)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background(color.card, in: .rect(cornerRadius: 20))
    }

    private func line(_ icon: String, _ text: String, highlight: String) -> some View {
        let value = Text(highlight).font(.DS.serif(size: 19, weight: .bold)).foregroundStyle(color.ink)
        return HStack(spacing: 10) {
            Image(systemName: icon).frame(width: 19).foregroundStyle(color.accent).accessibilityHidden(true)
            Text("\(value)\(text.dropFirst(highlight.count))").font(.DS.sans(size: 15)).foregroundStyle(color.secondary)
        }
        .frame(minHeight: 36)
    }
}

private struct ChallengeArc: View {
    let done: Int
    let total: Int
    let size: CGFloat
    let line: CGFloat
    let color: ChallengeColor
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Circle().strokeBorder(color.tint, lineWidth: line)
            .overlay {
                Circle().inset(by: line / 2).trim(from: 0, to: CGFloat(done) / CGFloat(max(total, 1)))
                    .stroke(color.accent, style: StrokeStyle(lineWidth: line, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.35), value: done)
            }
            .frame(width: size, height: size)
    }
}
