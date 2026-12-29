import SwiftUI
import Charts

/// Progress dashboard (wireframe Screen 7, v1 scope).
///
/// Widget stack, fixed order for v1 (Screen 8's reorder/hide
/// customization is a tracked follow-up):
///   1. Connect Apple Health card (until authorized)
///   2. Activity stat grid — steps / active energy / sleep / heart
///   3. Workouts — Health sessions (Watch/WHOOP/Oura via Health sync)
///   4. Exercise progression mini-chart → full Screen 5
///   5. Upcoming reminders (next 3)
///   6. Logging streak
///
/// Scope toggle: Today ↔ Week. Health data refreshes on appearance and
/// on foregrounding; journal-backed widgets (streak, reminders) refetch
/// on appearance.
struct DashboardScreen: View {
    /// Host navigation: land on the Today tab at a date (reminder rows,
    /// progression recents).
    var onOpenDay: (Date) -> Void = { _ in }

    private enum Scope: Hashable {
        case today, week
    }

    @State private var scope: Scope = .today
    /// `nil` until it has loaded. Kept through a failed refresh.
    @State private var streakDays: Set<Date>?
    @State private var streakLoadFailed = false
    @State private var upcoming: [ReminderCandidate] = []
    /// Most recently logged exercise + its history, for the mini chart.
    @State private var featuredExercise: Exercise? = nil
    @State private var featuredSamples: [WorkoutSetSample] = []
    @State private var isProgressSheetPresented = false

    @Environment(\.scenePhase) private var scenePhase

    private var health: HealthStore { .shared }

    var body: some View {
        NavigationStack {
            widgets
                .navigationTitle("Progress")
        }
    }

    private var widgets: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                scopePicker

                healthGate

                if health.connection == .connected {
                    if health.needsHeartRate { heartRateCard }
                    statGrid
                    workoutsCard
                    healthFooter
                }

                if featuredExercise != nil {
                    progressionCard
                }

                if !comingUp.isEmpty {
                    remindersCard
                }

                streakCard
            }
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .background(Color.DS.bg1)
        // Native manual-refetch gesture. Health reads are on-device and
        // cheap; this also refetches the journal-backed widgets.
        .refreshable { await refreshEverything() }
        .task(id: AuthStore.shared.currentUserId) {
            // Health and journal widgets load CONCURRENTLY — a slow or
            // wedged HealthKit daemon (seen on cloned test simulators)
            // must never starve the streak/reminders/progression cards,
            // and vice versa.
            async let healthLoad: Void = {
                #if DEBUG
                // Simulator verification: `-devSeedHealthData` writes a
                // deterministic week of samples (and requests the auth
                // itself) before the first read. No-op otherwise.
                await HealthDevSeeder.seedIfNeeded()
                #endif
                await HealthStore.shared.refreshConnection()
                await HealthStore.shared.refresh()
            }()
            await loadJournalWidgets()
            _ = await healthLoad
        }
        .onChange(of: scenePhase) { _, newPhase in
            if newPhase == .active {
                Task { await refreshEverything() }
            }
        }
        .sheet(isPresented: $isProgressSheetPresented) {
            if let exercise = featuredExercise {
                NavigationStack {
                    ExerciseProgressScreen(
                        exerciseId: exercise.id,
                        exerciseName: exercise.name,
                        onSelectDay: { day in
                            isProgressSheetPresented = false
                            onOpenDay(day)
                        }
                    )
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button("Done") { isProgressSheetPresented = false }
                                .fontWeight(.semibold)
                                .tint(Color.DS.sageDeep)
                        }
                    }
                }
                .presentationDragIndicator(.visible)
            }
        }
    }

    /// Full manual refresh: connection re-check + Health pull + journal
    /// widgets. Wired to pull-to-refresh and the footer button.
    private func refreshEverything() async {
        async let journal: Void = loadJournalWidgets()
        await health.refreshConnection()
        await health.refresh()
        await journal
    }

    /// "Apple Health · updated 10:24 AM" + a manual refresh affordance.
    /// Absolute time (not "2 min ago") so the stamp stays truthful
    /// without a ticking re-render; day prefix appears once the stamp
    /// is no longer from today.
    private var healthFooter: some View {
        HStack(spacing: 8) {
            Text(healthUpdatedLabel)
                .font(.DS.sans(size: 11, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.5))
            Spacer(minLength: 0)
            Button {
                Task { await refreshEverything() }
            } label: {
                if health.isLoading {
                    ProgressView()
                        .tint(Color.DS.sageDeep)
                        .scaleEffect(0.7)
                        .frame(width: 44, height: 44)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
            }
            .buttonStyle(.plain)
            .disabled(health.isLoading)
            .accessibilityLabel("Refresh Health data")
        }
        .padding(.horizontal, 2)
    }

    private var healthUpdatedLabel: String {
        guard let stamp = health.lastRefreshed else {
            return "Apple Health · not fetched yet"
        }
        let time = stamp.formatted(.dateTime.hour().minute())
        if Calendar.current.isDateInToday(stamp) {
            return "Apple Health · updated \(time)"
        }
        return "Apple Health · updated \(stamp.formatted(.dateTime.month(.abbreviated).day())), \(time)"
    }

    private func loadJournalWidgets() async {
        guard let userId = AuthStore.shared.currentUserId else { return }
        let cal = Calendar.current
        // Streak window: a year back is far beyond any realistic streak
        // we need to display precisely.
        if let since = cal.date(byAdding: .day, value: -366, to: cal.startOfDay(for: .now)) {
            do {
                streakDays = try await NotesRepository.shared.fetchActiveDays(userId: userId, since: since)
                streakLoadFailed = false
            } catch {
                streakLoadFailed = true
            }
        }
        if let saved = try? await NotesRepository.shared.fetchUpcomingReminders(userId: userId, limit: 8) {
            let store = TimelineStore.shared
            upcoming = (saved.filter { !store.unsentNoteIds.contains($0.noteId) } + store.unsentReminders)
                .sorted { $0.occurredAt < $1.occurredAt }
        }

        // Featured progression: the most recently logged catalog
        // exercise. Quietly absent until the user logs workouts.
        if ExerciseStore.shared.needsLoad {
            await ExerciseStore.shared.load(userId: userId)
        }
        if let (exerciseId, _) = ExerciseStore.shared.lastLogged.max(by: { $0.value.date < $1.value.date }),
           let exercise = ExerciseStore.shared.exercises.first(where: { $0.id == exerciseId }) {
            featuredExercise = exercise
            if let samples = try? await ExerciseRepository.shared.fetchHistory(
                exerciseId: exercise.id,
                userId: userId
            ) {
                featuredSamples = samples
            }
        } else {
            featuredExercise = nil
            featuredSamples = []
        }
    }

    // MARK: - Scope

    private var scopePicker: some View {
        Picker("Period", selection: $scope) {
            Text("Today").tag(Scope.today)
            Text("This Week").tag(Scope.week)
        }
        .pickerStyle(.segmented)
    }

    // MARK: - Health gate

    @ViewBuilder
    private var healthGate: some View {
        switch health.connection {
        case nil:
            EmptyView()
        case .unavailable:
            infoCard(
                icon: "heart.slash",
                title: "Health isn't available on this device",
                message: "Steps, sleep, and workout data need an iPhone with Apple Health."
            )
        case .needsRequest:
            connectCard
        case .connected:
            EmptyView()
        }
    }

    private var connectCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 10) {
                Image(systemName: "heart.text.square.fill")
                    .font(.system(size: 26, weight: .regular))
                    .foregroundStyle(Color.DS.sageDeep)
                Text("Connect Apple Health")
                    .font(.DS.sans(size: 17, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
            }
            Text("See your steps, sleep, heart data, and workouts here, next to what you journal. WHOOP, Oura, and Apple Watch all flow in automatically once they sync to Health.")
                .font(.DS.sans(size: 13, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.7))
                .lineSpacing(3)
            Button {
                Task { await health.connect() }
            } label: {
                Text("Connect")
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.bg1)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Color.DS.sageDeep)
            .controlSize(.large)
            .accessibilityIdentifier("connectHealthButton")
        }
        .padding(16)
        .background(cardSurface)
    }

    private func infoCard(icon: String, title: String, message: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 18, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
                Text(title)
                    .font(.DS.sans(size: 15, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
            }
            Text(message)
                .font(.DS.sans(size: 13, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.65))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(cardSurface)
    }

    // MARK: - Stat grid

    private var statGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 12) {
            stepsCard
            energyCard
            sleepCard
            heartCard
        }
    }

    private var stepsCard: some View {
        let value: String
        let caption: String
        switch scope {
        case .today:
            value = health.today?.steps.map { $0.formatted(.number.grouping(.automatic)) } ?? "—"
            caption = "steps today"
        case .week:
            value = health.averageSteps.map { Int($0.rounded()).formatted(.number.grouping(.automatic)) } ?? "—"
            caption = "avg steps · 7 days"
        }
        return metricCard(icon: "figure.walk", tint: Color.DS.activity, value: value, caption: caption)
    }

    private var energyCard: some View {
        let value: String
        let caption: String
        switch scope {
        case .today:
            value = health.today?.activeEnergyKcal.map { "\(Int($0.rounded()))" } ?? "—"
            caption = "active kcal today"
        case .week:
            let avg = HealthMath.average(health.week.map(\.activeEnergyKcal))
            value = avg.map { "\(Int($0.rounded()))" } ?? "—"
            caption = "avg active kcal"
        }
        return metricCard(icon: "flame", tint: Color.DS.workout, value: value, caption: caption)
    }

    private var sleepCard: some View {
        let hours: Double? = scope == .today
            ? health.today?.sleepHours
            : health.averageSleepHours
        let caption = scope == .today ? "sleep last night" : "avg sleep · 7 days"
        return VStack(alignment: .leading, spacing: 6) {
            metricHeader(icon: "moon.zzz", tint: Color.DS.sleep)
            Text(hours.map(formatHours) ?? "—")
                .font(.DS.sans(size: 24, weight: .bold))
                .foregroundStyle(Color.DS.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(.DS.sans(size: 11, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
            sleepSparkline
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(cardSurface)
    }

    /// Tiny 7-day sleep bar chart — the "pattern at a glance" hook.
    @ViewBuilder
    private var sleepSparkline: some View {
        let points = health.week.compactMap { day -> (Date, Double)? in
            day.sleepHours.map { (day.day, $0) }
        }
        if points.count >= 2 {
            Chart(points, id: \.0) { day, hours in
                BarMark(
                    x: .value("Day", day, unit: .day),
                    y: .value("Hours", hours),
                    width: .ratio(0.55)
                )
                .foregroundStyle(Color.DS.sleep.opacity(0.55))
                .cornerRadius(2)
            }
            .chartXAxis(.hidden)
            .chartYAxis(.hidden)
            .frame(height: 34)
            .padding(.top, 2)
        }
    }

    private var heartCard: some View {
        let rhr: String
        let caption: String
        switch scope {
        case .today:
            rhr = health.today?.restingHeartRate.map { "\(Int($0.rounded()))" } ?? "—"
            caption = "resting bpm"
        case .week:
            rhr = health.averageRestingHeartRate.map { "\(Int($0.rounded()))" } ?? "—"
            caption = "avg resting bpm"
        }
        let hrv = health.today?.hrvMs.map { "\(Int($0.rounded())) ms HRV" }
        return VStack(alignment: .leading, spacing: 6) {
            metricHeader(icon: "heart", tint: Color.DS.mood)
            Text(rhr)
                .font(.DS.sans(size: 24, weight: .bold))
                .foregroundStyle(Color.DS.ink)
            Text(caption)
                .font(.DS.sans(size: 11, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
            if let hrv {
                Text(hrv)
                    .font(.DS.sans(size: 11, weight: .regular))
                    .foregroundStyle(Color.DS.fg2.opacity(0.8))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(cardSurface)
    }

    /// 7.4 → "7h 24m"; sub-hour → "45m".
    private func formatHours(_ hours: Double) -> String {
        let totalMinutes = Int((hours * 60).rounded())
        let h = totalMinutes / 60
        let m = totalMinutes % 60
        if h == 0 { return "\(m)m" }
        return "\(h)h \(m)m"
    }

    private func metricCard(icon: String, tint: Color, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            metricHeader(icon: icon, tint: tint)
            Text(value)
                .font(.DS.sans(size: 24, weight: .bold))
                .foregroundStyle(Color.DS.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.6)
            Text(caption)
                .font(.DS.sans(size: 11, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(cardSurface)
    }

    private func metricHeader(icon: String, tint: Color) -> some View {
        Image(systemName: icon)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: 26, height: 26)
            .background(Circle().fill(tint.opacity(0.14)))
    }

    // MARK: - Workouts (Health sessions)

    @ViewBuilder
    private var workoutsCard: some View {
        let sessions = health.weekSessions.filter { scope == .week || Calendar.current.isDateInToday($0.start) }
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                SectionLabel(scope == .today ? "Workouts today" : "Workouts this week")
                Spacer()
                if scope == .week, !sessions.isEmpty {
                    let minutes = sessions.reduce(0) { $0 + ($1.summary.minutes ?? 0) }
                    Text("\(sessions.count) · \(minutes) min")
                        .font(.DS.sans(size: 12, weight: .regular))
                        .foregroundStyle(Color.DS.fg2)
                }
            }
            if sessions.isEmpty {
                Text(scope == .today
                     ? "Nothing yet. Sessions from Watch, WHOOP, or Oura show up here."
                     : "No sessions recorded this week.")
                    .font(.DS.sans(size: 13, weight: .regular))
                    .foregroundStyle(Color.DS.ink.opacity(0.55))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(sessions.prefix(4).enumerated()), id: \.element.id) { index, workout in
                        workoutRow(workout)
                        if index < min(sessions.count, 4) - 1 {
                            Divider().background(Color.DS.border1.opacity(0.6))
                        }
                    }
                }
                if sessions.count > 4 {
                    Text("+\(sessions.count - 4) more")
                        .font(.DS.sans(size: 12, weight: .regular))
                        .foregroundStyle(Color.DS.fg2)
                }
            }
        }
        .padding(14)
        .background(cardSurface)
    }

    private func workoutRow(_ workout: HealthSession) -> some View {
        HStack(spacing: 10) {
            Image(systemName: workout.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.DS.workout)
                .frame(width: 30, height: 30)
                .background(Circle().fill(Color.DS.workout.opacity(0.14)))
            VStack(alignment: .leading, spacing: 1) {
                Text(workout.activityName)
                    .font(.DS.sans(size: 14, weight: .medium))
                    .foregroundStyle(Color.DS.ink)
                Text(workoutSubtitle(workout))
                    .font(.DS.sans(size: 11, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
            }
            Spacer(minLength: 8)
            Text(workout.start.formatted(scope == .today
                ? .dateTime.hour().minute()
                : .dateTime.weekday(.abbreviated)))
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.fg2)
        }
        .padding(.vertical, 7)
    }

    private func workoutSubtitle(_ workout: HealthSession) -> String {
        let summary = workout.summary
        var parts = [summary.effortLine(showsLength: true)].compactMap(\.self)
        if let bpm = summary.averageHeartRate { parts.append("\(bpm) bpm") }
        parts.append(summary.source)
        return parts.joined(separator: " · ")
    }

    private var heartRateCard: some View {
        HStack(spacing: 12) {
            Image(systemName: "heart.fill")
                .foregroundStyle(Color.DS.sageDeep)
            Text("Workouts can show your heart rate too.")
                .font(.DS.sans(size: 14, weight: .regular))
                .foregroundStyle(Color.DS.ink)
            Spacer(minLength: 8)
            Button("Allow") { Task { await health.connect() } }
                .font(.DS.sans(size: 14, weight: .semibold))
                .buttonStyle(.bordered)
                .tint(Color.DS.sageDeep)
                .accessibilityLabel("Allow heart rate from Apple Health")
        }
        .padding(14)
        .background(cardSurface)
    }

    // MARK: - Progression mini-chart

    @ViewBuilder
    private var progressionCard: some View {
        if let exercise = featuredExercise {
            let metric = ExerciseProgressModel.availableMetrics(featuredSamples).first ?? .topSet
            let points = ExerciseProgressModel.dayPoints(
                ExerciseProgressModel.filter(featuredSamples, range: .threeMonths),
                metric: metric
            )
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    SectionLabel("Progression · \(exercise.name)")
                    Spacer()
                    Button("See all") { isProgressSheetPresented = true }
                        .font(.DS.sans(size: 13, weight: .semibold))
                        .foregroundStyle(Color.DS.sageDeep)
                        .buttonStyle(.plain)
                }
                if points.count >= 2 {
                    let unit = AppPreferencesStore.shared.weightUnit
                    let usesMiles = Locale.current.measurementSystem == .us
                    Chart(points) { point in
                        LineMark(
                            x: .value("Day", point.day, unit: .day),
                            y: .value(metric.title, metric.displayValue(
                                point.value, weightUnit: unit, usesMiles: usesMiles
                            ))
                        )
                        .foregroundStyle(Color.DS.sage)
                        .lineStyle(StrokeStyle(lineWidth: 2, lineCap: .round))
                        .interpolationMethod(.monotone)
                    }
                    .chartXAxis(.hidden)
                    // From the data's own floor. Starting at zero squashes a
                    // 200 to 225 lb climb into a flat line.
                    .chartYScale(domain: .automatic(includesZero: false))
                    .chartYAxis {
                        AxisMarks(position: .trailing, values: .automatic(desiredCount: 3)) { value in
                            AxisValueLabel {
                                if let v = value.as(Double.self) {
                                    Text("\(Int(v.rounded()))")
                                        .font(.DS.sans(size: 9, weight: .regular))
                                        .foregroundStyle(Color.DS.fg2)
                                }
                            }
                        }
                    }
                    .frame(height: 90)
                } else {
                    Text("Log \(exercise.name) a couple of times and the trend line appears.")
                        .font(.DS.sans(size: 13, weight: .regular))
                        .foregroundStyle(Color.DS.ink.opacity(0.55))
                }
            }
            .padding(14)
            .background(cardSurface)
        }
    }

    // MARK: - Upcoming reminders

    /// The next three. Filtered here too, since some may have passed since
    /// they were fetched.
    private var comingUp: [ReminderCandidate] {
        Array(upcoming.filter { $0.occurredAt > .now }.prefix(3))
    }

    private var remindersCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            SectionLabel("Coming up")
            VStack(spacing: 0) {
                ForEach(Array(comingUp.enumerated()), id: \.element.noteId) { index, reminder in
                    Button {
                        onOpenDay(Calendar.current.startOfDay(for: reminder.occurredAt))
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "bell")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Color.DS.appointment)
                                .frame(width: 28, height: 28)
                                .background(Circle().fill(Color.DS.appointment.opacity(0.14)))
                            Text(reminder.title.isEmpty ? "Reminder" : reminder.title)
                                .font(.DS.sans(size: 14, weight: .medium))
                                .foregroundStyle(Color.DS.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            Text(ReminderHeaderRow.scheduleText(for: reminder.occurredAt))
                                .font(.DS.sans(size: 12, weight: .regular))
                                .foregroundStyle(Color.DS.fg2)
                        }
                        .padding(.vertical, 8)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    if index < comingUp.count - 1 {
                        Divider().background(Color.DS.border1.opacity(0.6))
                    }
                }
            }
        }
        .padding(14)
        .background(cardSurface)
    }

    // MARK: - Streak

    private var streakCard: some View {
        let days = streakDays ?? []
        let streak = StreakMath.currentStreak(activeDays: days, today: .now)
        let pending = StreakMath.todayPending(activeDays: days, today: .now)
        let (title, caption) = if streakDays != nil {
            (streak == 0 ? "Start a streak" : "\(streak)-day streak", streakCaption(streak: streak, pending: pending))
        } else if streakLoadFailed {
            ("Couldn't load your streak", "Pull down to try again.")
        } else {
            ("Your streak", "Counting your days…")
        }
        return HStack(spacing: 12) {
            Image(systemName: "flame")
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Color.DS.workout)
                .frame(width: 38, height: 38)
                .background(Circle().fill(Color.DS.workout.opacity(0.14)))
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.DS.sans(size: 17, weight: .semibold))
                    .foregroundStyle(Color.DS.ink)
                Text(caption)
                    .font(.DS.sans(size: 12, weight: .regular))
                    .foregroundStyle(Color.DS.fg2)
            }
            Spacer(minLength: 0)
        }
        .padding(14)
        .background(cardSurface)
    }

    private func streakCaption(streak: Int, pending: Bool) -> String {
        if streak == 0 { return "Log anything today and it counts." }
        if pending { return "Log something today to keep it going." }
        return "Today's logged. See you tomorrow."
    }

    // MARK: - Shared surface

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(Color.DS.bg2)
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(Color.DS.border1, lineWidth: 0.5)
            )
    }
}

#Preview("Light") {
    DashboardScreen()
}

#Preview("Dark") {
    DashboardScreen().preferredColorScheme(.dark)
}
