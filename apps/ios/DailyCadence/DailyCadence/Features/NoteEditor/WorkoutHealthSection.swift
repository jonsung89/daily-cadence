import SwiftUI

/// Heart rate and calories for the workout being written, from Apple Health.
/// Most workouts get theirs on their own after saving; this shows them, takes
/// them off, or picks a session when the times are too far apart to tell.
struct WorkoutHealthSection: View {
    @Bindable var draft: NoteDraftStore
    let date: Date
    let noteId: UUID?

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var drawn: CGFloat = 0

    private var store: HealthStore { .shared }

    var body: some View {
        Group {
            if let health = draft.details.health {
                recorded(health)
            } else {
                let sessions = choices
                if !sessions.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Recorded that day")
                            .font(.DS.sans(size: 13, weight: .medium))
                            .foregroundStyle(Color.DS.ink.opacity(0.7))
                            .accessibilityAddTraits(.isHeader)
                        ForEach(sessions) { session in choice(session) }
                    }
                }
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.28), value: draft.details.health)
        .sensoryFeedback(.selection, trigger: draft.details.health?.sessionId)
        .task {
            guard store.connection == nil else { return }
            await store.refreshConnection()
            await store.refresh()
        }
    }

    // MARK: - Added

    private func recorded(_ health: HealthSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label(health.source, systemImage: "heart.fill")
                    .font(.DS.sans(size: 13, weight: .semibold))
                    .foregroundStyle(Color.DS.ink.opacity(0.75))
                Spacer()
                Button("Remove", role: .destructive) { remove() }
                    .font(.DS.sans(size: 13, weight: .medium))
                    .tint(Color.DS.ink.opacity(0.75))
                    .frame(minHeight: 44)
                    .accessibilityLabel("Remove recorded numbers")
            }
            FlowLayout(spacing: 22, rowSpacing: 10, alignment: .leading) {
                if let value = health.averageHeartRate { figure("\(value)", "Avg heart rate") }
                if let value = health.maxHeartRate { figure("\(value)", "Max") }
                if let value = health.kcal { figure("\(value)", "kcal") }
                if let line = HealthSummary(sessionId: "", source: "", distanceMeters: health.distanceMeters)
                    .effortLine(showsLength: false) { figure(line, "Distance") }
            }
            if let rates = health.heartRates {
                HeartRateLine(rates: rates)
                    .trim(from: 0, to: drawn)
                    .stroke(Color.DS.sageDeep, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
                    .frame(height: 44)
                    .accessibilityHidden(true)
                    .onAppear {
                        withAnimation(reduceMotion ? nil : .easeOut(duration: 0.7)) { drawn = 1 }
                    }
            }
            if health.averageHeartRate == nil, store.needsHeartRate {
                Button("Show heart rate") { Task { await allowHeartRate() } }
                    .font(.DS.sans(size: 14, weight: .semibold))
                    .tint(Color.DS.sageDeep)
                    .frame(minHeight: 44)
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 4)
        .padding(.bottom, 14)
        .background(Color.DS.bg2.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .transition(.opacity)
    }

    private func figure(_ value: String, _ label: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.DS.sans(size: 20, weight: .semibold))
                .foregroundStyle(Color.DS.ink)
            Text(label)
                .font(.DS.sans(size: 12, weight: .regular))
                .foregroundStyle(Color.DS.ink.opacity(0.7))
        }
        .accessibilityElement(children: .combine)
    }

    // MARK: - Choosing

    /// That day's sessions no other workout has, closest first.
    private var choices: [HealthSession] {
        let taken = Set(TimelineStore.shared.notes(for: date)
            .filter { $0.id != noteId && !HealthMatcher.isUntouchedImport($0) }
            .compactMap(\.healthImportUUID))
        return Array(store.weekSessions
            .filter { Calendar.current.isDate($0.start, inSameDayAs: date) && $0.ids.isDisjoint(with: taken) }
            .sorted { abs($0.start.timeIntervalSince(date)) < abs($1.start.timeIntervalSince(date)) }
            .prefix(3))
    }

    private func choice(_ session: HealthSession) -> some View {
        Button { use(session) } label: {
            HStack(spacing: 12) {
                Image(systemName: session.systemImage)
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(Color.DS.sageDeep)
                    .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(session.activityName)
                        .font(.DS.sans(size: 15, weight: .medium))
                        .foregroundStyle(Color.DS.ink)
                    Text("\((session.start..<max(session.start, session.end)).formatted(.interval.hour().minute())) · \(session.sourceName)")
                        .font(.DS.sans(size: 13, weight: .regular))
                        .foregroundStyle(Color.DS.ink.opacity(0.7))
                }
                Spacer(minLength: 8)
                Text("Add")
                    .font(.DS.sans(size: 14, weight: .semibold))
                    .foregroundStyle(Color.DS.sageDeep)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .background(Color.DS.bg2.opacity(0.7), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .combine)
        .accessibilityHint("Adds its time, heart rate and calories to this workout")
    }

    private func use(_ session: HealthSession) {
        drawn = 0
        draft.details.health = session.summary
        draft.details.healthHidden = nil
        if (draft.workoutDurationSeconds ?? 0) <= 0 {
            draft.occurredAt = session.start
            draft.workoutDurationSeconds = Int(session.end.timeIntervalSince(session.start) / 60) * 60
        }
    }

    private func remove() {
        draft.details.health = nil
        draft.details.healthHidden = true
    }

    private func allowHeartRate() async {
        await store.connect()
        guard let id = draft.details.health?.sessionId,
              let session = store.weekSessions.first(where: { $0.ids.contains(id) }) else { return }
        draft.details.health = session.summary
    }
}
