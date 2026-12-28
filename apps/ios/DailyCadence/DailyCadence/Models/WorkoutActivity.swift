import Foundation

/// A class or activity that isn't sets and reps: yoga, Pilates, HIIT.
///
/// Notes store the name itself (`"activity": "Hot yoga"`), so a class the
/// user types in works like a built-in one. This list only offers names and
/// gives them an icon.
struct WorkoutActivity: Identifiable, Hashable {
    let name: String
    let systemImage: String

    var id: String { name }

    struct Group: Identifiable {
        let title: String
        let activities: [WorkoutActivity]
        var id: String { title }
    }

    /// Offered right on the page. The rest are under "See all".
    static let popular = ["Yoga", "Hot yoga", "Pilates", "HIIT", "Cycling", "Barre", "Boxing"]

    static let groups: [Group] = [
        group("Studio", [
            ("Yoga", "figure.yoga"), ("Hot yoga", "figure.yoga"), ("Vinyasa yoga", "figure.yoga"),
            ("Yin yoga", "figure.yoga"), ("Pilates", "figure.pilates"), ("Reformer Pilates", "figure.pilates"),
            ("Barre", "figure.barre"), ("Dance", "figure.dance"), ("Stretching", "figure.flexibility"),
            ("Meditation", "figure.mind.and.body"), ("Tai chi", "figure.taichi"),
        ]),
        group("Training", [
            ("HIIT", "figure.highintensity.intervaltraining"), ("Boot camp", "figure.mixed.cardio"),
            ("Circuit training", "figure.cross.training"), ("Core", "figure.core.training"),
            ("Step class", "figure.step.training"), ("Boxing", "figure.boxing"),
            ("Kickboxing", "figure.kickboxing"), ("Martial arts", "figure.martial.arts"),
        ]),
        group("Cardio", [
            ("Cycling", "figure.outdoor.cycle"), ("Indoor cycling", "figure.indoor.cycle"),
            ("Running", "figure.run"), ("Walking", "figure.walk"), ("Hiking", "figure.hiking"),
            ("Swimming", "figure.pool.swim"), ("Rowing", "figure.rower"), ("Elliptical", "figure.elliptical"),
            ("Stair climbing", "figure.stairs"), ("Jump rope", "figure.jumprope"),
        ]),
        group("Sports", [
            ("Basketball", "figure.basketball"), ("Climbing", "figure.climbing"), ("Golf", "figure.golf"),
            ("Pickleball", "figure.pickleball"), ("Skiing", "figure.skiing.downhill"),
            ("Snowboarding", "figure.snowboarding"), ("Soccer", "figure.indoor.soccer"),
            ("Tennis", "figure.tennis"), ("Volleyball", "figure.volleyball"),
        ]),
    ]

    private static func group(_ title: String, _ items: [(String, String)]) -> Group {
        Group(title: title, activities: items.map { WorkoutActivity(name: $0.0, systemImage: $0.1) })
    }

    static func systemImage(for name: String) -> String {
        groups.lazy.flatMap(\.activities).first { $0.name == name }?.systemImage ?? "figure.mixed.cardio"
    }

    /// What typed text is saved as: the built-in name when it's one of those
    /// ("hot  YOGA" is "Hot yoga"), otherwise the text itself. `nil` if blank.
    static func name(from typed: String) -> String? {
        let text = typed.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !text.isEmpty else { return nil }
        let known = groups.lazy.flatMap(\.activities).first {
            $0.name.localizedCaseInsensitiveCompare(text) == .orderedSame
        }
        return known?.name ?? String(text.prefix(Exercise.maxNameLength))
    }

    /// The names to offer on the page: what the user has done lately, then
    /// popular ones, always including the one that's picked.
    static func choices(recent: [String], picked: String?) -> [String] {
        var names = Array(recent.prefix(3))
        names += popular.filter { !names.contains($0) }
        names = Array(names.prefix(8))
        if let picked, !names.contains(picked) { names.insert(picked, at: 0) }
        return names
    }
}

/// How hard a class felt.
enum WorkoutEffort: String, Codable, CaseIterable, Identifiable {
    case easy, medium, hard

    var id: String { rawValue }
    var title: String { rawValue.capitalized }
}

/// Start and end of a workout. Notes store the start and a length.
enum WorkoutTime {
    /// The length from `start` to the next time the clock shows `end`'s hour
    /// and minute, so 11:30 PM to 12:15 AM is 45 minutes. Zero when they're
    /// the same.
    static func seconds(from start: Date, toClockTimeOf end: Date, calendar: Calendar = .current) -> Int {
        let start = wholeMinute(start, calendar: calendar)
        let time = calendar.dateComponents([.hour, .minute], from: end)
        guard let next = calendar.nextDate(
            after: start.addingTimeInterval(-1), matching: time, matchingPolicy: .nextTime
        ) else { return 0 }
        return Int(next.timeIntervalSince(start))
    }

    /// `nil` without a length.
    static func end(start: Date, seconds: Int?, calendar: Calendar = .current) -> Date? {
        guard let seconds, seconds > 0 else { return nil }
        return wholeMinute(start, calendar: calendar).addingTimeInterval(TimeInterval(seconds))
    }

    /// A first guess when an end is added: now, if the workout could have
    /// just finished, otherwise an hour.
    static func suggestedSeconds(start: Date, now: Date = .now, calendar: Calendar = .current) -> Int {
        let elapsed = Int(now.timeIntervalSince(wholeMinute(start, calendar: calendar))) / 60 * 60
        return (5 * 60...6 * 3600).contains(elapsed) ? elapsed : 3600
    }

    /// "52 min", "1 hr 5 min"
    static func length(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(
            .units(allowed: [.hours, .minutes], width: .abbreviated)
        ).replacingOccurrences(of: ", ", with: " ")
    }

    /// "7:05 AM", or "7:02 – 7:54 AM · 52 min". The day comes first unless
    /// it's today.
    static func label(start: Date, seconds: Int?, calendar: Calendar = .current) -> String {
        var text = calendar.isDateInToday(start)
            ? "" : start.formatted(.dateTime.month(.abbreviated).day()) + ", "
        if let seconds, let end = end(start: start, seconds: seconds, calendar: calendar), end > start {
            // "7:02 – 7:54 AM": the system leaves out an AM that repeats.
            text += (start..<end).formatted(.interval.hour().minute()) + " · " + length(seconds)
        } else {
            text += start.formatted(.dateTime.hour().minute())
        }
        return text
    }

    private static func wholeMinute(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .minute, for: date)?.start ?? date
    }
}
