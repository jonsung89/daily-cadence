import Foundation
import OSLog
import UIKit

#if DEBUG
/// Seeds one realistic week (Sunday → Saturday of the current week)
/// exercising EVERY card variant the app renders: text notes (with and
/// without messages), stat / list / quote structured variants, workout
/// notes with full set logs + durations, media notes (programmatically
/// rendered images uploaded through the real Storage pipeline), a
/// future appointment reminder with notification offsets, and a yearly
/// milestone. Dev-account demo data via the production repositories.
///
/// Launch-arg gated (`-devSeedDemoWeek`), one-shot per simulator
/// install, compiled out of Release.
enum DemoWeekSeeder {
    private static let seededDefaultsKey = "DailyCadence.dev.demoWeekSeeded"
    private static let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "DemoWeekSeeder")

    static func seedIfRequested(userId: UUID) async {
        guard ProcessInfo.processInfo.arguments.contains("-devSeedDemoWeek"),
              !UserDefaults.standard.bool(forKey: seededDefaultsKey)
        else { return }

        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        let weekStart = cal.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        func day(_ offset: Int, _ hour: Int, _ minute: Int) -> Date {
            let base = cal.date(byAdding: .day, value: offset, to: weekStart) ?? weekStart
            return cal.date(bySettingHour: hour, minute: minute, second: 0, of: base) ?? base
        }
        let lb = WeightUnit.pounds

        var notes: [MockNote] = []

        // ---- Sunday (0): slow day
        notes.append(MockNote(occurredAt: day(0, 8, 40), type: .sleep,
            content: .stat(title: "Slept", value: "8h 05m", sub: "Slept in. No alarm feels illegal.")))
        notes.append(MockNote(occurredAt: day(0, 10, 15), type: .meal,
            content: .list(title: "Farmers market haul", items: ["Heirloom tomatoes", "Sourdough", "Peaches", "Basil", "Eggs"])))
        notes.append(MockNote(occurredAt: day(0, 16, 30), type: .activity,
            content: .text(title: "Long walk · 4.1 mi", message: AttributedString("River loop with Sarah. Golden hour the whole way back."))))
        notes.append(MockNote(occurredAt: day(0, 21, 45), type: .mood,
            content: .quote(text: "Slow mornings fix more than I give them credit for.")))

        // ---- Monday (1): upper body + book
        notes.append(MockNote(occurredAt: day(1, 6, 50), type: .sleep,
            content: .stat(title: "Slept", value: "7h 10m", sub: "Up before the alarm.")))
        notes.append(MockNote(occurredAt: day(1, 7, 30), type: .workout,
            content: .text(title: "Push day", message: AttributedString("Bench moving well. Shoulder felt fine on overhead.")),
            tags: ["push"],
            workoutEntries: [
                WorkoutEntry(name: "Bench Press", sets: [
                    WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: 135)),
                    WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: 165)),
                    WorkoutSet(reps: 6, weightKg: lb.kgValue(fromDisplay: 185)),
                    WorkoutSet(reps: 6, weightKg: lb.kgValue(fromDisplay: 185)),
                ]),
                WorkoutEntry(name: "Overhead Press", sets: [
                    WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: 95)),
                    WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: 95)),
                    WorkoutSet(reps: 6, weightKg: lb.kgValue(fromDisplay: 105)),
                ]),
                WorkoutEntry(name: "Incline Dumbbell Press", sets: [
                    WorkoutSet(reps: 10, weightKg: lb.kgValue(fromDisplay: 60)),
                    WorkoutSet(reps: 10, weightKg: lb.kgValue(fromDisplay: 60)),
                    WorkoutSet(reps: 8, weightKg: lb.kgValue(fromDisplay: 70)),
                ]),
                WorkoutEntry(name: "Lateral Raise", sets: [
                    WorkoutSet(reps: 15, weightKg: lb.kgValue(fromDisplay: 20)),
                    WorkoutSet(reps: 15, weightKg: lb.kgValue(fromDisplay: 20)),
                    WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 25)),
                ]),
                WorkoutEntry(name: "Triceps Pushdown", sets: [
                    WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 50)),
                    WorkoutSet(reps: 12, weightKg: lb.kgValue(fromDisplay: 50)),
                    WorkoutSet(reps: 10, weightKg: lb.kgValue(fromDisplay: 60)),
                ]),
            ],
            workoutDurationSeconds: 58 * 60))
        notes.append(MockNote(occurredAt: day(1, 12, 30), type: .meal,
            content: .text(title: "Meal prep lunch", message: AttributedString("Chicken, rice, broccoli x4 containers. Future me says thanks."))))
        notes.append(MockNote(occurredAt: day(1, 21, 30), type: .book,
            content: .text(title: "Project Hail Mary · ch. 12-15", message: AttributedString("Rocky is the best character in years. One more chapter turned into three."))))

        // ---- Tuesday (2): pets + recipe + photo
        notes.append(MockNote(occurredAt: day(2, 7, 5), type: .sleep,
            content: .stat(title: "Slept", value: "6h 45m", sub: "Late night reading. Worth it.")))
        notes.append(MockNote(occurredAt: day(2, 9, 0), type: .pets,
            content: .text(title: "Miso · vet checkup", message: AttributedString("Annual exam clean. 11.2 lb, down half a pound. Rabies booster next visit.")),
            tags: ["pets-vet"]))
        notes.append(MockNote(occurredAt: day(2, 13, 10), type: .meal,
            content: .text(title: "Kimchi fried rice", message: AttributedString("Used the overripe kimchi. Fried egg on top, gochujang butter."))))
        notes.append(MockNote(occurredAt: day(2, 19, 0), type: .recipe,
            content: .text(title: "Gochujang butter noodles", message: AttributedString("3 tbsp butter, 1 tbsp gochujang, splash of pasta water, honey. 10 minutes flat. Keeper.")),
            tags: ["weeknight"]))
        if let sunset = renderedPhoto(kind: .sunset) {
            notes.append(MockNote(occurredAt: day(2, 20, 25), type: .media,
                content: .media(MediaPayload(kind: .image, data: sunset, posterData: nil,
                    aspectRatio: 4.0/3.0, caption: "Balcony sunset. No filter.", capturedAt: day(2, 20, 24)))))
        }
        notes.append(MockNote(occurredAt: day(2, 22, 10), type: .mood,
            content: .text(title: "Content", message: AttributedString("Quiet day. The good kind of tired."))))

        // ---- Wednesday (3): today-ish (fills around existing dev data)
        notes.append(MockNote(occurredAt: day(3, 6, 55), type: .sleep,
            content: .stat(title: "Slept", value: "7h 32m", sub: "Solid. One wake around 3.")))
        notes.append(MockNote(occurredAt: day(3, 12, 45), type: .meal,
            content: .text(title: "Chipotle bowl", message: AttributedString("Double chicken, no rice regrets."))))
        notes.append(MockNote(occurredAt: day(3, 15, 20), type: .general,
            content: .text(title: "App idea", message: AttributedString("Weekly review screen: pull the week's workouts, meals, moods into one recap card. Sunday evening ritual."))))
        if let latte = renderedPhoto(kind: .latte) {
            notes.append(MockNote(occurredAt: day(3, 10, 5), type: .media,
                content: .media(MediaPayload(kind: .image, data: latte, posterData: nil,
                    aspectRatio: 1.0, caption: "New café by the office. Oat flat white.", capturedAt: day(3, 10, 4)))))
        }

        // ---- Thursday (4): appointment reminder (future)
        notes.append(MockNote(occurredAt: day(4, 14, 0), type: .appointment,
            content: .text(title: "Dentist · cleaning", message: AttributedString("Ask about the night guard.")),
            notificationOffsets: [1440, 60],
            tags: ["dental"]))
        notes.append(MockNote(occurredAt: day(4, 18, 30), type: .activity,
            content: .text(title: "Evening run · 5k planned", message: AttributedString("Easy pace, new shoes' first outing."))))

        // ---- Friday (5): milestone + dinner
        notes.append(MockNote(occurredAt: day(5, 19, 0), type: .milestone,
            content: .text(title: "3 years lifting", message: AttributedString("Started with the empty bar in 2023. Squat went 45 → 225.")),
            notificationOffsets: [1440],
            repeatRule: RepeatRule(kind: .yearly),
            tags: ["gym"]))
        notes.append(MockNote(occurredAt: day(5, 20, 0), type: .meal,
            content: .list(title: "Date night · Nari", items: ["Kimchi jjigae", "Galbi", "Makgeolli", "Hotteok for dessert"])))

        // ---- Saturday (6): hike plan
        notes.append(MockNote(occurredAt: day(6, 9, 0), type: .activity,
            content: .text(title: "Hike · Eagle Peak trail", message: AttributedString("6.2 mi, 1,400 ft gain. Pack layers, summit wind is real.")),
            notificationOffsets: [720],
            tags: ["travel"]))

        var inserted = 0
        for note in notes {
            do {
                try await NotesRepository.shared.insert(note, userId: userId)
                inserted += 1
            } catch {
                log.error("Demo insert failed (\(note.timelineTitle)): \(error)")
            }
        }
        UserDefaults.standard.set(true, forKey: seededDefaultsKey)
        log.info("Demo week seeded: \(inserted)/\(notes.count) notes")
    }

    // MARK: - Rendered demo photos

    private enum PhotoKind { case sunset, latte }

    /// Renders a soft gradient composition and returns JPEG bytes —
    /// stands in for a real photo so media cards + the Storage upload
    /// path get exercised without bundling assets.
    private static func renderedPhoto(kind: PhotoKind) -> Data? {
        let size = kind == .latte ? CGSize(width: 1000, height: 1000) : CGSize(width: 1200, height: 900)
        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { ctx in
            let cg = ctx.cgContext
            let colors: [CGColor]
            switch kind {
            case .sunset:
                colors = [UIColor(hex: 0xF6C48E).cgColor,
                          UIColor(hex: 0xE98A6C).cgColor,
                          UIColor(hex: 0x8C5A74).cgColor]
            case .latte:
                colors = [UIColor(hex: 0xEADFD2).cgColor,
                          UIColor(hex: 0xC9A87F).cgColor,
                          UIColor(hex: 0x8A6748).cgColor]
            }
            let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                      colors: colors as CFArray, locations: [0, 0.55, 1])!
            cg.drawLinearGradient(gradient,
                                  start: .zero,
                                  end: CGPoint(x: 0, y: size.height),
                                  options: [])
            // A grounding element: sun disc / cup circle.
            cg.setFillColor(UIColor.white.withAlphaComponent(kind == .sunset ? 0.85 : 0.9).cgColor)
            let d: CGFloat = kind == .sunset ? 180 : 520
            let rect = kind == .sunset
                ? CGRect(x: size.width * 0.62, y: size.height * 0.30, width: d, height: d)
                : CGRect(x: (size.width - d) / 2, y: (size.height - d) / 2, width: d, height: d)
            cg.fillEllipse(in: rect)
            if kind == .latte {
                cg.setFillColor(UIColor(hex: 0xB08354).cgColor)
                cg.fillEllipse(in: rect.insetBy(dx: 40, dy: 40))
            }
        }
        return image.jpegData(compressionQuality: 0.82)
    }
}
#endif
