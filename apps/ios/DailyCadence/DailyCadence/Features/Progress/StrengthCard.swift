import Charts
import SwiftUI

/// A year of one exercise at a glance. Only there for people who log sets.
struct StrengthCard: View {
    let onOpenDay: (Date) -> Void

    @AppStorage("progress.exercise") private var picked = ""

    private static let shown = 6

    var body: some View {
        let exercises = Self.exercises(), store = ProgressStore.shared
        if let exercise = exercises.first(where: { $0.id.uuidString == picked }) ?? exercises.first {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text("Strength").font(.DS.sans(size: 16, weight: .semibold)).foregroundStyle(Color.DS.ink).accessibilityAddTraits(.isHeader)
                    Spacer()
                    NavigationLink("All exercises") { AllExercisesScreen(onOpenDay: onOpenDay) }
                        .font(.DS.sans(size: 14, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .buttonStyle(.plain)
                        .frame(minHeight: 44)
                }
                .padding(.bottom, -8)
                if exercises.count > 1 { chips(Array(exercises.prefix(Self.shown)), exercise) }
                if store.history[exercise.id] == nil, store.failedHistory.contains(exercise.id) {
                    failed(exercise)
                } else {
                    NavigationLink {
                        ExerciseProgressScreen(exerciseId: exercise.id, exerciseName: exercise.name, onSelectDay: onOpenDay)
                    } label: {
                        detail(exercise).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(14)
            .background(Color.DS.bg2, in: .rect(cornerRadius: 14))
            .task(id: "\(exercise.id) \(store.historyAttempt)") { await store.loadHistory(of: exercise.id) }
        }
    }

    private func failed(_ exercise: Exercise) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Couldn't load \(exercise.name).").font(.DS.small).foregroundStyle(Color.DS.fg2)
            Button("Try again") { ProgressStore.shared.retryHistory(of: exercise.id) }
                .font(.DS.sans(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.sageDeep)
                .buttonStyle(.plain)
                .frame(minHeight: 44)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Everything with a logged set, latest first.
    static func exercises() -> [Exercise] {
        let store = ExerciseStore.shared
        return store.exercises.filter { store.lastLogged[$0.id] != nil }
            .sorted { (store.lastLogged[$0.id]?.date ?? .distantPast, $1.name) > (store.lastLogged[$1.id]?.date ?? .distantPast, $0.name) }
    }

    private func chips(_ exercises: [Exercise], _ selected: Exercise) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(exercises) { exercise in
                    let isOn = exercise.id == selected.id
                    Button { withAnimation(.snappy(duration: 0.25)) { picked = exercise.id.uuidString } } label: {
                        Text(exercise.name)
                            .font(.DS.sans(size: 13, weight: .medium))
                            .foregroundStyle(isOn ? Color.DS.fgOnAccent : Color.DS.ink)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(isOn ? Color.DS.sage : Color.DS.bg1, in: .capsule)
                            .padding(.vertical, 5)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isOn ? .isSelected : [])
                }
            }
        }
        .contentMargins(.horizontal, 14, for: .scrollContent)
        .padding(.horizontal, -14)
        .sensoryFeedback(.selection, trigger: picked)
    }

    @ViewBuilder
    private func detail(_ exercise: Exercise) -> some View {
        if let samples = ProgressStore.shared.history[exercise.id] {
            if let strength = LookBack.strength(samples, today: .now) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(Self.text(strength.latest, strength.metric)).font(.DS.sans(size: 24, weight: .semibold)).foregroundStyle(Color.DS.ink)
                        Text(Self.story(strength)).font(.DS.small).foregroundStyle(Color.DS.fg2)
                    }
                    if strength.points.count > 1 { StrengthChart(strength: strength) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityElement(children: .combine)
                .accessibilityHint("Shows the whole history.")
            } else {
                Text("Nothing logged in the last year.").font(.DS.small).foregroundStyle(Color.DS.fg2).frame(maxWidth: .infinity, minHeight: 60, alignment: .leading)
            }
        } else {
            ProgressView().frame(maxWidth: .infinity, minHeight: 160)
        }
    }

    /// "155 lb × 5"
    static func text(_ point: ExerciseProgressModel.DayPoint, _ metric: ExerciseProgressModel.Metric) -> String {
        let amount = amount(point.value, metric)
        return metric == .topSet ? point.reps.map { "\(amount) × \($0)" } ?? amount : amount
    }

    static func amount(_ value: Double, _ metric: ExerciseProgressModel.Metric) -> String {
        switch metric {
        case .topSet, .estOneRepMax: return AppPreferencesStore.shared.weightUnit.formattedWithUnit(fromKg: value)
        case .distance:
            let isMiles = Locale.current.measurementSystem == .us
            return "\((value / (isMiles ? 1609.344 : 1000)).formatted(.number.precision(.fractionLength(0...1)))) \(isMiles ? "mi" : "km")"
        case .duration: return NoteDetails.length(max(1, Int((value / 60).rounded())))
        case .mostReps: return value == 1 ? "1 rep" : "\(Int(value)) reps"
        }
    }

    static func story(_ strength: LookBack.Strength, today: Date = .now) -> String {
        guard strength.points.count > 1 else { return "Log it again and you'll see how it changes." }
        let since = LookBack.since(strength.first.day, today: today)
        // A small wobble isn't a change.
        if strength.gain > strength.first.value * 0.01 { return "Up \(amount(strength.gain, strength.metric)) since \(since)" }
        if strength.best.value > strength.latest.value * 1.01 { return "Your best was \(amount(strength.best.value, strength.metric)) in \(LookBack.since(strength.best.day, today: today))" }
        return "Steady since \(since)"
    }
}

/// The best set of each day, over the last year.
struct StrengthChart: View {
    let strength: LookBack.Strength
    var color = Color.DS.sage

    var body: some View {
        let unit = AppPreferencesStore.shared.weightUnit, usesMiles = Locale.current.measurementSystem == .us
        func shown(_ point: ExerciseProgressModel.DayPoint) -> Double { strength.metric.displayValue(point.value, weightUnit: unit, usesMiles: usesMiles) }
        let ends = [strength.points.first, strength.points.last].compactMap { $0 }
        return VStack(spacing: 6) {
            Chart {
                ForEach(strength.points) { point in
                    LineMark(x: .value("Day", point.day), y: .value(strength.metric.title, shown(point)))
                        .foregroundStyle(color)
                        .lineStyle(StrokeStyle(lineWidth: 2.5, lineCap: .round, lineJoin: .round))
                        .interpolationMethod(.monotone)
                }
                ForEach(ends) { point in
                    PointMark(x: .value("Day", point.day), y: .value(strength.metric.title, shown(point)))
                        .foregroundStyle(color)
                        .symbolSize(60)
                }
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            // From its own floor, or a climb from 200 to 225 looks flat.
            .chartYScale(domain: .automatic(includesZero: false))
            .frame(height: 96)
            .accessibilityHidden(true)
            HStack {
                Text("\(strength.first.day.formatted(.dateTime.month(.abbreviated).day())): \(StrengthCard.text(strength.first, strength.metric))")
                Spacer()
                Text(strength.points.last.map { Calendar.current.isDateInToday($0.day) ? "Today" : $0.day.formatted(.dateTime.month(.abbreviated).day()) } ?? "")
            }
            .font(.DS.sans(size: 12))
            .foregroundStyle(Color.DS.fg2)
        }
    }
}

/// Every exercise that's been logged.
struct AllExercisesScreen: View {
    let onOpenDay: (Date) -> Void
    @State private var search = ""

    var body: some View {
        let store = ExerciseStore.shared
        let exercises = StrengthCard.exercises().filter { search.isEmpty || $0.name.localizedStandardContains(search) }
        List(exercises) { exercise in
            NavigationLink {
                ExerciseProgressScreen(exerciseId: exercise.id, exerciseName: exercise.name, onSelectDay: onOpenDay)
            } label: {
                VStack(alignment: .leading, spacing: 2) {
                    Text(exercise.name).font(.DS.sans(size: 16, weight: .medium)).foregroundStyle(Color.DS.ink)
                    if let last = store.lastLogged[exercise.id] { Text(line(last)).font(.DS.small).foregroundStyle(Color.DS.fg2) }
                }
                .padding(.vertical, 2)
            }
            .listRowBackground(Color.DS.bg2)
        }
        .scrollContentBackground(.hidden)
        .background(Color.DS.bg1)
        .overlay { if exercises.isEmpty { ContentUnavailableView.search(text: search) } }
        .searchable(text: $search, prompt: "Find an exercise")
        .navigationTitle("Exercises")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func line(_ last: ExerciseLastLogged) -> String {
        let day = last.date.formatted(.dateTime.month(.abbreviated).day())
        guard let kg = last.weightKg else { return day }
        let weight = AppPreferencesStore.shared.weightUnit.formattedWithUnit(fromKg: kg)
        return "\(last.reps.map { "\(weight) × \($0)" } ?? weight), \(day)"
    }
}
