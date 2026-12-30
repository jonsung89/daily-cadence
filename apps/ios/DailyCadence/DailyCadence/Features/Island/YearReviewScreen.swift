import SwiftUI

/// Looking back at a year of goals, and moving on to the next island.
struct YearReviewScreen: View {
    let year: Int
    /// The year to move on to, when this one just ended.
    let next: Int?
    let onSail: () -> Void

    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                if let review {
                    VStack(alignment: .leading, spacing: 16) {
                        counts(review)
                        if review.total > 0 { months(review) }
                        ForEach(review.lines) { line($0) }
                        built(review.island)
                    }
                    .padding(16)
                }
            }
            .background(Color.DS.bg1)
            .navigationTitle("Your \(String(year))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
            .safeAreaInset(edge: .bottom) {
                if let next {
                    VStack(spacing: 6) {
                        Button {
                            dismiss()
                            onSail()
                        } label: {
                            Text("Sail to \(String(next))")
                                .font(.DS.sans(size: 16, weight: .semibold))
                                .foregroundStyle(Color.DS.fgOnAccent)
                                .frame(maxWidth: .infinity, minHeight: 50)
                                .background(Color.DS.sage, in: .capsule)
                                .contentShape(.capsule)
                        }
                        .buttonStyle(.plain)
                        Text("A new island for the new year. Your goals come along, and you can visit this one anytime.")
                            .font(.DS.sans(size: 13))
                            .foregroundStyle(Color.DS.fg2)
                            .multilineTextAlignment(.center)
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.bar)
                }
            }
        }
    }

    private var review: YearReview? {
        guard let island = IslandStore.shared.islands.first(where: { $0.year == year }), let end = CalendarDay("\(year + 1)-01-01") else { return nil }
        return YearReview(island: island, monthly: GoalStore.shared.monthly(from: island.start, to: end), goals: GoalStore.shared.goals)
    }

    private func counts(_ review: YearReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("\(review.island.name) island").font(.DS.sans(size: 17, weight: .semibold)).foregroundStyle(Color.DS.ink)
            HStack(alignment: .top) {
                ForEach(YearReview.counts(review.island), id: \.label) { count in
                    VStack(alignment: .leading, spacing: 0) {
                        Text("\(count.number)").font(.DS.sans(size: 26, weight: .semibold)).foregroundStyle(Color.DS.ink)
                        Text(count.label).font(.DS.sans(size: 13)).foregroundStyle(Color.DS.fg2)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
    }

    private func months(_ review: YearReview) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(review.fullestMonth.map { "\(Calendar.current.standaloneMonthSymbols[$0 - 1]) was your fullest month" } ?? "Month by month")
                .font(.DS.sans(size: 15, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
            MonthBars(months: review.months, color: Color.DS.sage, height: 72, showsLabels: true)
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func line(_ line: YearReview.Line) -> some View {
        HStack(spacing: 12) {
            GoalIcon(symbol: line.goal?.symbol ?? "leaf", color: line.color)
            VStack(alignment: .leading, spacing: 2) {
                Text(line.goal?.name ?? "A goal you've moved on from")
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                Text("\(line.total) \(line.total == 1 ? line.goal?.unit.one ?? "day" : line.goal?.unit.many ?? "days")")
                    .font(.DS.small)
                    .foregroundStyle(Color.DS.fg2)
            }
            Spacer(minLength: 8)
            MonthBars(months: line.months, color: line.color.main, height: 30).frame(width: 96)
        }
        .padding(14)
        .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func built(_ island: Island) -> some View {
        if !island.built.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Text("What you built").font(.DS.sans(size: 15, weight: .semibold)).foregroundStyle(Color.DS.ink)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 72), spacing: 10)], spacing: 10) {
                    ForEach(island.built, id: \.item) { built in
                        VStack(spacing: 4) {
                            IslandPicture(item: built.item, tint: built.tint, seed: island.seed)
                                .frame(width: 60, height: 60)
                                .background(Color.DS.sageSoft, in: .rect(cornerRadius: 12))
                            Text(built.item.name).font(.DS.sans(size: 12)).foregroundStyle(Color.DS.ink).lineLimit(1)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            .padding(14)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
        }
    }
}

/// Twelve small bars, January first.
private struct MonthBars: View {
    let months: [Int]
    let color: Color
    let height: CGFloat
    var showsLabels = false

    var body: some View {
        let most = max(1, months.max() ?? 1)
        HStack(alignment: .bottom, spacing: showsLabels ? 6 : 2) {
            ForEach(months.indices, id: \.self) { month in
                VStack(spacing: 4) {
                    Capsule()
                        .fill(months[month] > 0 ? color : Color.DS.border1)
                        .frame(height: months[month] > 0 ? max(4, height * CGFloat(months[month]) / CGFloat(most)) : 3)
                    if showsLabels {
                        Text(Calendar.current.veryShortStandaloneMonthSymbols[month]).font(.DS.sans(size: 10)).foregroundStyle(Color.DS.fg2)
                    }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .frame(height: height + (showsLabels ? 18 : 0), alignment: .bottom)
        .accessibilityHidden(true)
    }
}
