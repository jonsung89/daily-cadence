import Foundation

extension Challenge {
    /// "January 4 to March 19"
    var datesText: String {
        func text(_ day: CalendarDay) -> String { day.date().formatted(.dateTime.month(.wide).day()) }
        return "\(text(startsOn)) to \(text(endsOn))"
    }

    var historyDates: String {
        guard let left = leftAt else { return datesText }
        let end = min(endsOn, day(at: left))
        let startText = startsOn.date().formatted(.dateTime.month(.wide).day())
        if end < startsOn { return "Scheduled for \(startText)" }
        let endText = end.date().formatted(.dateTime.month(.wide).day())
        return end == startsOn ? startText : "\(startText) to \(endText)"
    }

    /// What the stickers on its vision board show now.
    var boardFacts: VisionBoardFacts {
        let store = ChallengeStore.shared
        let day = store.day(id, on: displayDay(today: store.today(for: self)))
        return VisionBoardFacts(dayNumber: number(of: day.day), length: length, tasksDone: day.doneCount(of: self), tasks: tasks(on: day.day).count,
                                mark: day.isComplete(for: self) ? day.mark : nil, color: color, name: name, dates: historyDates)
    }
}
