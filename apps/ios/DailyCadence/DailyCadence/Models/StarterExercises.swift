import Foundation

/// Common exercises offered in the picker, so a first workout doesn't start
/// with typing every name. One joins the user's own list when it's first used.
enum StarterExercises {
    /// The ids only tell rows apart in the picker. They're never saved.
    static let all: [Exercise] = groups.flatMap { muscleGroups, names in
        names.map { Exercise(id: UUID(), name: $0, muscleGroups: muscleGroups, createdAt: .distantPast) }
    }
    .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }

    private static let groups: [([MuscleGroup], [String])] = [
        ([.chest], ["Bench Press", "Cable Fly", "Chest Press Machine", "Dumbbell Bench Press", "Incline Bench Press", "Incline Dumbbell Press"]),
        ([.chest, .arms], ["Dip", "Push-Up"]),
        ([.back], ["Barbell Row", "Dumbbell Row", "Lat Pulldown", "Seated Cable Row", "T-Bar Row"]),
        ([.back, .arms], ["Chin-Up", "Pull-Up"]),
        ([.back, .legs], ["Deadlift", "Romanian Deadlift"]),
        ([.legs], [
            "Back Squat", "Bulgarian Split Squat", "Front Squat", "Goblet Squat", "Hip Thrust", "Leg Curl",
            "Leg Extension", "Leg Press", "Standing Calf Raise", "Walking Lunge",
        ]),
        ([.shoulders], ["Dumbbell Shoulder Press", "Face Pull", "Lateral Raise", "Overhead Press", "Rear Delt Fly"]),
        ([.arms], ["Barbell Curl", "Dumbbell Curl", "Hammer Curl", "Overhead Triceps Extension", "Skull Crusher", "Triceps Pushdown"]),
        ([.core], ["Cable Crunch", "Hanging Leg Raise", "Plank", "Russian Twist", "Sit-Up"]),
        ([.cardio], ["Cycling", "Elliptical", "Jump Rope", "Rowing Machine", "Running", "Stair Climber", "Swimming", "Treadmill", "Walking"]),
        ([.flexibility], ["Stretching", "Yoga"]),
    ]
}
