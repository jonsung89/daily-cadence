import Foundation

extension Challenge {
    var lengthText: String { length == 1 ? "1 day" : "\(length) days" }

    func isPast(today: CalendarDay) -> Bool {
        let status = status(today: today)
        return status == .finished || status == .left
    }

    func displayDay(today: CalendarDay) -> CalendarDay {
        min(max(leftAt.map { day(at: $0) } ?? today, startsOn), endsOn)
    }

    func endTitle(daysDone: Int) -> String {
        if leftAt != nil { return name }
        guard daysDone == length else { return "\(name) is finished" }
        return length == 1 ? "You finished day 1" : "You did all \(length) days"
    }

    func canMarkEndSeen(today: CalendarDay, lastDay: ChallengeDay) -> Bool {
        switch status(today: today) {
        case .finished, .left: true
        case .active, .upcoming: lastDay.day == endsOn && lastDay.isComplete(for: self)
        }
    }

    func canCheck(_ day: CalendarDay, today: CalendarDay) -> Bool {
        status(today: today) == .active && contains(day) && day <= today
    }

    func missedDays(in store: ChallengeStore) -> [CalendarDay] {
        missingTasks(in: store).days
    }

    /// A day can gain a missing task without changing the list of missed dates.
    func missingTasks(in store: ChallengeStore, evenIfUpdating: Bool = false) -> MissedTaskRows {
        var rows = MissedTaskRows()
        guard let current = store.challenge(id), let last = store.missedDay(current, evenIfUpdating: evenIfUpdating) else { return rows }
        for number in 1...current.number(of: last) {
            let day = current.day(numbered: number)
            guard !current.keptGoing.contains(day) else { continue }
            let record = store.day(id, on: day)
            rows.include(current.tasks(on: day).filter { !record.isDone($0.id) }, on: day)
        }
        return rows
    }

    func missedTitle(days: [CalendarDay], today: CalendarDay, store: ChallengeStore) -> String {
        guard !days.isEmpty else { return "All done" }
        guard days.count == 1, let day = days.first else { return "\(days.count) days have things left" }
        let date = day == today.adding(-1) ? "Yesterday" : day.date().formatted(.dateTime.month(.wide).day())
        let count = tasks(on: day).count - store.day(id, on: day).doneCount(of: self)
        let left = count.formatted(.number)
        let words = ["one", "two", "three", "four", "five", "six", "seven", "eight", "nine", "ten", "eleven", "twelve"]
        return "\(date) has \(words.indices.contains(count - 1) ? words[count - 1] : left) left"
    }
}

extension ChallengeDay {
    func needsPhoto(for task: ChallengeTask) -> Bool {
        task.kind == .photo && !isDone(task.id) && photos.isEmpty
    }

    /// Only this day's pictures, and only after the user asks.
    func photosForSharing(include: Bool = false) -> [Photo] {
        include ? photos.filter { !removedPhotos.contains($0.id) } : []
    }
}

extension ChallengeTask {
    var dayTitle: String {
        guard kind == .read, name == "Read", let amount, let unit else { return name }
        return "Read \(unit.text(amount))"
    }

    func dayDetail(_ entry: ChallengeDay.Entry?, source: String?) -> String? {
        let goal = dayTitle == name ? amountText ?? (kind == .photo ? "Photo or short video" : nil) : detail
        guard let entry, entry.isDone, entry.noteId != nil else { return goal }
        let amount = entry.amount.flatMap { unit?.text($0) }
        if let book = entry.book {
            return amount.map { "\($0) of \(book)" } ?? book
        }
        return amount.map { "\($0) from \(source ?? "your note")" } ?? goal
    }
}

extension ChallengeStore.Book {
    var pageText: String {
        var text = "Page \(page)"
        if let pageCount { text += " of \(pageCount)" }
        if let daysLeft, daysLeft > 0 {
            text += daysLeft == 1 ? ", about 1 day left" : ", about \(daysLeft) days left"
        }
        return text
    }
}

extension ChallengeProgress {
    var streakText: String {
        let current = streak == 1 ? "1 day in a row" : "\(streak) days in a row"
        return bestToShow.map { "\(current), best \($0)" } ?? current
    }

    var remainingText: String { daysToGo == 1 ? "1 day to go" : "\(daysToGo) days to go" }
}

/// Compare the same day and task list, so opening a finished day or editing
/// the challenge doesn't count as doing the last task.
struct ChallengeCheck: Equatable {
    let day: CalendarDay
    let tasks: [UUID]
    let complete: Bool

    init(_ record: ChallengeDay, for challenge: Challenge) {
        day = record.day
        tasks = challenge.tasks(on: record.day).map(\.id)
        complete = record.isComplete(for: challenge)
    }

    func finished(since before: Self, today: CalendarDay) -> Bool {
        day == today && day == before.day && tasks == before.tasks && !before.complete && complete
    }
}
