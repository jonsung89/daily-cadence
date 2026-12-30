import Foundation

/// A year of goals, ready to look back on.
struct YearReview {
    struct Line: Identifiable {
        let id: UUID
        /// `nil` for a goal that was deleted since.
        let goal: Goal?
        let color: GoalColor
        /// Days done in each month, January first.
        let months: [Int]
        let total: Int
    }

    let island: Island
    /// Most done first.
    let lines: [Line]
    /// Everything, by month.
    let months: [Int]

    var total: Int { months.reduce(0, +) }

    /// 1 = January. `nil` when nothing stands out.
    var fullestMonth: Int? {
        guard let most = months.max(), most > 0, months.count(where: { $0 == most }) == 1, months.count(where: { $0 > 0 }) > 1 else { return nil }
        return months.firstIndex(of: most).map { $0 + 1 }
    }

    init(island: Island, monthly: [UUID: [CalendarDay: Int]], goals: [Goal]) {
        self.island = island
        let lines: [Line] = island.plots.compactMap { plot in
            // December before the year counts with January, like it does on
            // the island.
            var months = Array(repeating: 0, count: 12)
            for (month, days) in monthly[plot.goalId] ?? [:] { months[month.year < island.year ? 0 : month.month - 1] += days }
            let total = months.reduce(0, +), goal = goals.first { $0.id == plot.goalId }
            return total > 0 ? Line(id: plot.goalId, goal: goal, color: goal?.color ?? .sage, months: months, total: total) : nil
        }
        .sorted { $0.total > $1.total }
        self.lines = lines
        months = (0..<12).map { month in lines.reduce(0) { $0 + $1.months[month] } }
    }

    static func counts(_ island: Island) -> [(number: Int, label: String)] {
        [(island.tasks, island.tasks == 1 ? "task" : "tasks"), (island.treeCount, island.treeCount == 1 ? "tree" : "trees"),
         (island.built.count, island.built.count == 1 ? "thing built" : "things built")]
            .filter { $0.0 > 0 || $0.1 == "tasks" }
    }
}
