import Foundation
import OSLog

#if DEBUG
/// Seeds the dev account with a realistic strength-training history so
/// workout cards, the progression chart, and the dashboard have honest
/// data to render on the simulator: four leg days across three weeks
/// with progressive overload, written through the real
/// `ExerciseRepository` + `NotesRepository` pipeline (catalog links,
/// `workout_sets` view rows, last-logged captions all live).
///
/// Launch-arg gated (`-devSeedLegDays`), one-shot per simulator install,
/// compiled out of Release.
enum WorkoutDevSeeder {
    private static let seededDefaultsKey = "DailyCadence.dev.legDaysSeeded"
    private static let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "WorkoutDevSeeder")

    static func seedIfRequested(userId: UUID) async {
        guard ProcessInfo.processInfo.arguments.contains("-devSeedLegDays"),
              !UserDefaults.standard.bool(forKey: seededDefaultsKey)
        else { return }

        let lb = WeightUnit.pounds

        do {
            // Catalog (find-or-create keeps this idempotent-ish even if
            // the one-shot flag is cleared).
            let squat = try await ExerciseRepository.shared.create(name: "Back Squat", muscleGroups: [.legs], userId: userId)
            let rdl = try await ExerciseRepository.shared.create(name: "Romanian Deadlift", muscleGroups: [.legs, .back], userId: userId)
            let legPress = try await ExerciseRepository.shared.create(name: "Leg Press", muscleGroups: [.legs], userId: userId)
            let lunge = try await ExerciseRepository.shared.create(name: "Walking Lunge", muscleGroups: [.legs], userId: userId)
            let legCurl = try await ExerciseRepository.shared.create(name: "Leg Curl", muscleGroups: [.legs], userId: userId)
            let calfRaise = try await ExerciseRepository.shared.create(name: "Standing Calf Raise", muscleGroups: [.legs], userId: userId)
            let plank = try await ExerciseRepository.shared.create(name: "Plank", muscleGroups: [.core], userId: userId)

            let cal = Calendar.current
            let today = cal.startOfDay(for: .now)

            // Four sessions: 21 / 14 / 7 days ago at 6:30 PM, plus today
            // at 7:15 AM. `week` drives the progressive overload.
            let sessions: [(daysAgo: Int, hour: Int, minute: Int, week: Int, note: String)] = [
                (21, 18, 30, 0, "First heavy leg day in a while. Kept squats conservative."),
                (14, 18, 30, 1, "Added 10 lb to squats. RDLs felt smooth."),
                (7, 18, 30, 2, "Strong day. Depth felt better with the narrower stance."),
                (0, 7, 15, 3, "Morning session. New top set on squats, legs are done."),
            ]

            for s in sessions {
                guard let day = cal.date(byAdding: .day, value: -s.daysAgo, to: today),
                      let when = cal.date(bySettingHour: s.hour, minute: s.minute, second: 0, of: day)
                else { continue }
                let w = Double(s.week)

                // Squats: 2 warmup + 3 working sets, +10 lb per week on
                // the working weight, top-set rep taper.
                let squatWork = 185.0 + 10.0 * w
                let entries: [WorkoutEntry] = [
                    WorkoutEntry(exerciseId: squat.id, name: squat.name, note: "High bar", sets: [
                        WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: 135)),
                        WorkoutSet(reps: 5, weightKg: lb.kgValue(fromDisplay: 155)),
                        WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: squatWork)),
                        WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: squatWork)),
                        WorkoutSet(reps: s.week >= 2 ? 6 : 8, weightKg: lb.kgValue(fromDisplay: squatWork + 10)),
                    ]),
                    WorkoutEntry(exerciseId: rdl.id, name: rdl.name, sets: [
                        WorkoutSet(reps: 10, weightKg: lb.kgValue(fromDisplay: 135 + 5 * w)),
                        WorkoutSet(reps: 10, weightKg: lb.kgValue(fromDisplay: 135 + 5 * w)),
                        WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: 145 + 5 * w)),
                    ]),
                    WorkoutEntry(exerciseId: legPress.id, name: legPress.name, sets: [
                        WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 270 + 20 * w)),
                        WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 270 + 20 * w)),
                        WorkoutSet(reps: 10, weightKg: lb.kgValue(fromDisplay: 290 + 20 * w)),
                    ]),
                    WorkoutEntry(exerciseId: lunge.id, name: lunge.name, note: "25 lb dumbbells", sets: [
                        WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 50)),
                        WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 50)),
                    ]),
                    WorkoutEntry(exerciseId: legCurl.id, name: legCurl.name, sets: [
                        WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 90 + 5 * w)),
                        WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 90 + 5 * w)),
                        WorkoutSet(reps: 10, weightKg: lb.kgValue(fromDisplay: 100 + 5 * w)),
                    ]),
                    WorkoutEntry(exerciseId: calfRaise.id, name: calfRaise.name, sets: [
                        WorkoutSet(reps: 15, weightKg: lb.kgValue(fromDisplay: 135)),
                        WorkoutSet(reps: 15, weightKg: lb.kgValue(fromDisplay: 135)),
                        WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 155)),
                    ]),
                    WorkoutEntry(exerciseId: plank.id, name: plank.name, sets: [
                        WorkoutSet(durationSeconds: 60),
                        WorkoutSet(durationSeconds: 60),
                        WorkoutSet(durationSeconds: 45),
                    ]),
                ]

                let note = MockNote(
                    occurredAt: when,
                    type: .workout,
                    content: .text(title: "Leg day", message: AttributedString(s.note)),
                    tags: ["legs"],
                    workoutEntries: entries,
                    workoutDurationSeconds: (62 + s.week * 3) * 60
                )
                try await NotesRepository.shared.insert(note, userId: userId)
                log.info("Seeded leg day \(s.daysAgo)d ago (week \(s.week))")
            }

            UserDefaults.standard.set(true, forKey: seededDefaultsKey)
            log.info("Leg-day seed complete")
        } catch {
            log.error("Leg-day seed failed: \(error)")
        }
    }
}
#endif
