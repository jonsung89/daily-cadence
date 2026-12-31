import Charts
import SwiftUI

extension ProgressTopic {
    var color: Color {
        switch self {
        case .sleep: Color.DS.sleep
        case .steps: Color.DS.activity
        case .workouts, .energy: Color.DS.workout
        case .mood: Color.DS.mood
        case .books: Color.DS.book
        case .writing: Color.DS.sage
        case .heart: Color.DS.mood
        }
    }

    /// Shown big.
    func text(_ value: Double) -> String {
        switch self {
        case .sleep: NoteDetails.length(Int((value * 60).rounded()))
        case .steps: "\(Int(value.rounded()).formatted()) a day"
        case .workouts, .writing, .books: Int(value.rounded()).formatted()
        case .mood: NoteDetails.Mood(rawValue: Int(value.rounded()))?.title ?? ""
        case .heart: "\(Int(value.rounded())) bpm"
        case .energy: "\(Int(value.rounded()).formatted()) kcal a day"
        }
    }

    /// Next to the 30 days before.
    func change(_ comparison: LookBack.Comparison) -> String {
        guard let before = comparison.before else { return "Last 30 days" }
        let difference = comparison.now - before, size = abs(difference)
        let small: Double = switch self {
        case .sleep: 10.0 / 60
        case .steps: max(250, before * 0.05)
        case .energy: max(20, before * 0.05)
        case .mood: 0.25
        case .heart: 1
        case .workouts, .writing, .books: 1
        }
        guard size >= small else { return isCount ? "Same as the month before" : "About the same as before" }
        let more = difference > 0
        return switch self {
        case .sleep: "\(NoteDetails.length(Int((size * 60).rounded()))) \(more ? "more" : "less") than before"
        case .steps: "\(Int((size / 10).rounded() * 10).formatted()) \(more ? "more" : "fewer") than before"
        case .energy: "\(Int((size / 5).rounded() * 5)) \(more ? "more" : "less") than before"
        case .heart: "\(Int(size.rounded())) \(more ? "higher" : "lower") than before"
        case .mood: more ? "Better than the month before" : "A bit lower than the month before"
        case .workouts, .writing, .books: "\(Int(size.rounded())) \(more ? "more" : "fewer") than the month before"
        }
    }

    /// Not finished until the day is.
    var includesToday: Bool { self != .steps && self != .energy }
}

/// One thing over time.
struct TopicScreen: View {
    let topic: ProgressTopic
    let onOpenDay: (Date) -> Void

    @State private var span: LookBack.Span
    @State private var touched: Date?

    init(topic: ProgressTopic, span: LookBack.Span = .month, onOpenDay: @escaping (Date) -> Void) {
        (self.topic, self.onOpenDay) = (topic, onOpenDay)
        _span = State(initialValue: span)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if topic == .books { books } else { history }
            }
            .padding(16)
            .readableWidth()
        }
        .background(Color.DS.bg1)
        .navigationTitle(topic.title)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: History

    @ViewBuilder
    private var history: some View {
        let days = ProgressStore.shared.days(topic, health: HealthStore.shared.year), today = TimelineStore.shared.currentDay
        let bars = LookBack.bars(days, span: span, isCount: topic.isCount, today: .now)
        let comparison = LookBack.compare(days, isCount: topic.isCount, includesToday: topic.includesToday, today: today)
        Picker("Show", selection: $span) { ForEach(LookBack.Span.allCases) { Text($0.title).tag($0) } }
            .pickerStyle(.segmented)
        VStack(alignment: .leading, spacing: 12) {
            if !bars.isEmpty { headline(days, bars, comparison) }
            if bars.isEmpty {
                Text("Nothing in this stretch.").font(.DS.small).foregroundStyle(Color.DS.fg2).frame(maxWidth: .infinity, minHeight: 180)
            } else {
                chart(bars)
            }
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        if topic == .mood, let pattern = ProgressStore.shared.moodPattern(health: HealthStore.shared.year) { self.pattern(pattern) }
        if topic == .writing { streak(days) }
        if topic == .workouts { sessions }
        if let source { Text(source).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2) }
    }

    @ViewBuilder
    private func headline(_ days: LookBack.Days, _ bars: [LookBack.Bar], _ comparison: LookBack.Comparison?) -> some View {
        let picked = touched.flatMap { date in bars.last { $0.start <= date } }
        VStack(alignment: .leading, spacing: 2) {
            Text(picked.map { short($0.value) } ?? main(days, bars) ?? "").font(.DS.sans(size: 26, weight: .semibold)).foregroundStyle(Color.DS.ink)
                .contentTransition(.numericText())
            Text(picked.map { label($0.start) } ?? (span == .month ? comparison.map(topic.change) : nil) ?? caption)
                .font(.DS.small).foregroundStyle(Color.DS.fg2)
        }
        .accessibilityElement(children: .combine)
    }

    private var caption: String {
        let stretch = span == .month ? "the last 30 days" : span == .threeMonths ? "the last 3 months" : "the last year"
        return topic.isCount ? "In \(stretch)" : "On average over \(stretch)"
    }

    /// The whole stretch as one number.
    private func main(_ days: LookBack.Days, _ bars: [LookBack.Bar]) -> String? {
        guard let first = bars.first?.start else { return nil }
        let today = Calendar.current.startOfDay(for: .now)
        let values = days.filter { $0.key >= first && $0.key <= .now && (topic.includesToday || $0.key < today) }.map(\.value)
        guard !values.isEmpty else { return nil }
        if topic == .mood { return LookBack.moodTitle(values) }
        let total = values.reduce(0, +)
        return topic.isCount ? count(total) : topic.text(total / Double(values.count))
    }

    private func short(_ value: Double) -> String {
        topic.isCount ? count(value) : span == .month ? topic.text(value).replacingOccurrences(of: " a day", with: "") : topic.text(value)
    }

    private func count(_ value: Double) -> String {
        let number = Int(value.rounded())
        return topic == .writing ? (number == 1 ? "1 day" : "\(number) days") : number == 1 ? "1 workout" : "\(number) workouts"
    }

    private func label(_ start: Date) -> String {
        switch span {
        case .month: start.formatted(.dateTime.weekday(.wide).month(.wide).day())
        case .threeMonths: "Week of \(start.formatted(.dateTime.month(.wide).day()))"
        case .year: start.formatted(.dateTime.month(.wide).year())
        }
    }

    private func chart(_ bars: [LookBack.Bar]) -> some View {
        Chart(bars) { bar in
            if topic == .heart {
                LineMark(x: .value("Day", bar.start, unit: span.unit), y: .value(topic.title, bar.value))
                    .foregroundStyle(topic.color)
                    .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                    .interpolationMethod(.monotone)
            } else {
                BarMark(x: .value("Day", bar.start, unit: span.unit), y: .value(topic.title, bar.value), width: .ratio(0.62))
                    .foregroundStyle(topic.color.opacity(isDimmed(bar, bars) ? 0.35 : 0.85))
                    .cornerRadius(3)
            }
        }
        .chartXSelection(value: $touched)
        .chartXScale(domain: domain)
        .chartYScale(domain: .automatic(includesZero: topic != .heart))
        .modifier(ValueAxis(isMood: topic == .mood, isHidden: topic.isCount && span == .month))
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: span == .year ? 6 : 4)) { _ in
                AxisValueLabel(format: span == .year ? .dateTime.month(.narrow) : .dateTime.month(.abbreviated).day())
            }
        }
        // Axis labels don't grow, or they'd cover each other. The numbers
        // above do, and VoiceOver reads every bar.
        .dynamicTypeSize(...DynamicTypeSize.xLarge)
        .frame(height: 200)
        .sensoryFeedback(.selection, trigger: touched.flatMap { date in bars.last { $0.start <= date }?.start })
    }

    /// The whole stretch, so three days don't fill it.
    private var domain: ClosedRange<Date> {
        let calendar = Calendar.current, current = calendar.dateInterval(of: span.unit, for: .now) ?? DateInterval(start: .now, duration: 0)
        return (calendar.date(byAdding: span.unit, value: 1 - span.count, to: current.start) ?? current.start)...current.end
    }

    private func isDimmed(_ bar: LookBack.Bar, _ bars: [LookBack.Bar]) -> Bool {
        guard let touched else { return false }
        return bars.last { $0.start <= touched } != bar
    }

    private var source: String? {
        switch topic {
        case .steps, .heart, .energy: "From Apple Health."
        case .sleep: HealthStore.shared.connection == .connected ? "From Apple Health, and your sleep notes on other nights." : "From your sleep notes."
        case .workouts: "Counts every workout note."
        case .mood, .books, .writing: nil
        }
    }

    // MARK: Extras

    private func pattern(_ pattern: LookBack.Pattern) -> some View {
        let with = ProgressTopic.mood.text(pattern.with), without = ProgressTopic.mood.text(pattern.without)
        return HStack(alignment: .top, spacing: 12) {
            Image(systemName: "sparkles").foregroundStyle(topic.color).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(pattern.text).font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink)
                Text(with == without ? "From \(pattern.daysWith + pattern.daysWithout) days in the last three months."
                     : "\(with) on average over \(pattern.daysWith) of those days, \(without.lowercased()) on the other \(pattern.daysWithout). From the last three months.")
                    .font(.DS.small).foregroundStyle(Color.DS.fg2).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func streak(_ days: LookBack.Days) -> some View {
        let run = StreakMath.currentStreak(activeDays: Set(days.keys), today: .now)
        if run > 1 {
            Label("\(run) days in a row right now", systemImage: "sun.max")
                .font(.DS.sans(size: 15, weight: .medium))
                .foregroundStyle(Color.DS.ink)
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        }
    }

    @ViewBuilder
    private var sessions: some View {
        let sessions = HealthStore.shared.weekSessions
        if !sessions.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                title("This week, from Apple Health")
                VStack(spacing: 0) {
                    ForEach(sessions) { session in
                        row(session)
                        if session.id != sessions.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 14)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            }
        }
    }

    private func row(_ session: HealthSession) -> some View {
        let summary = session.summary
        let facts = [summary.effortLine(showsLength: true), summary.averageHeartRate.map { "\($0) bpm" }, summary.source].compactMap { $0 }
        return Button { onOpenDay(Calendar.current.startOfDay(for: session.start)) } label: {
            HStack(spacing: 12) {
                Image(systemName: session.systemImage).font(.system(size: 16)).foregroundStyle(topic.color).frame(width: 26).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.activityName).font(.DS.sans(size: 15, weight: .medium)).foregroundStyle(Color.DS.ink)
                    Text(facts.joined(separator: " · ")).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
                }
                Spacer(minLength: 8)
                Text(session.start.formatted(.dateTime.weekday(.abbreviated))).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
            }
            .multilineTextAlignment(.leading)
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityHint("Opens the day.")
    }

    // MARK: Books

    @ViewBuilder
    private var books: some View {
        let notes = ProgressStore.shared.notes, calendar = Calendar.current
        let years = Set(LookBack.finished(notes, in: .distantPast..<Date.now).map { calendar.component(.year, from: $0.day) })
        let reading = LookBack.reading(notes, since: calendar.date(byAdding: .month, value: -3, to: .now) ?? .now)
        list("Reading now", reading)
        ForEach(years.sorted(by: >), id: \.self) { year in
            if let start = calendar.date(from: DateComponents(year: year)), let end = calendar.date(from: DateComponents(year: year + 1)) {
                let finished = LookBack.finished(notes, in: start..<end)
                list("Finished in \(String(year)): \(finished.count)", finished)
            }
        }
        Text("A book counts when its note says Finished.").font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
    }

    @ViewBuilder
    private func list(_ heading: String, _ books: [LookBack.Book]) -> some View {
        if !books.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                title(heading)
                VStack(spacing: 0) {
                    ForEach(books) { book in
                        Button { onOpenDay(Calendar.current.startOfDay(for: book.day)) } label: {
                            HStack(spacing: 12) {
                                BookCoverView(title: book.title, cover: book.cover, height: 54, maxWidth: 42).frame(width: 42)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(book.title).font(.DS.sans(size: 15, weight: .medium)).foregroundStyle(Color.DS.ink)
                                    if let author = book.author { Text(author).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2) }
                                }
                                Spacer(minLength: 8)
                                Text(book.day.formatted(.dateTime.month(.abbreviated).day())).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
                            }
                            .multilineTextAlignment(.leading)
                            .padding(.vertical, 9)
                            .frame(minHeight: 44)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Opens the day.")
                        if book.id != books.last?.id { Divider() }
                    }
                }
                .padding(.horizontal, 14)
                .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            }
        }
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink).accessibilityAddTraits(.isHeader)
    }
}

/// Moods on the side instead of 1 to 5, and nothing when every bar is one.
private struct ValueAxis: ViewModifier {
    let isMood: Bool
    let isHidden: Bool

    func body(content: Content) -> some View {
        if isMood {
            content.chartYScale(domain: 0...5).chartYAxis {
                AxisMarks(values: [1, 3, 5]) { value in
                    AxisGridLine()
                    AxisValueLabel { Text(value.as(Int.self).flatMap(NoteDetails.Mood.init)?.title ?? "") }
                }
            }
        } else {
            content.chartYAxis(isHidden ? .hidden : .automatic)
        }
    }
}
