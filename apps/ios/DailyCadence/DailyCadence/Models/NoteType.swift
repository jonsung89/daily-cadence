import SwiftUI

/// What kind of note it is: its name, icon and color, and which extra fields
/// the editor shows. Either one the app ships with or one the user made.
///
/// `.general` is what a new note starts as. `.media` is given to a photo or
/// video saved on its own.
nonisolated enum NoteType: RawRepresentable, Identifiable, Hashable, Codable, Sendable {
    case general
    case workout
    case meal
    case sleep
    case mood
    case activity
    case pets
    case book
    case recipe
    case reminder
    case appointment
    case milestone
    case media
    /// One of the user's own, or one this version of the app doesn't know.
    /// The id is its row in `note_types`; `NoteTypeStore` has its name and
    /// look. Without a row it shows as a plain "Note" and still saves back
    /// with the same id.
    case custom(UUID)

    static let builtIn: [NoteType] = [
        .general, .workout, .meal, .sleep, .mood, .activity, .pets, .book, .recipe, .reminder, .appointment, .milestone, .media,
    ]

    private static let customPrefix = "custom:"

    /// The `slug` of a built-in type, or "custom:" and an id. Kept in files on
    /// this device.
    var rawValue: String {
        switch self {
        case .general:     "general"
        case .workout:     "workout"
        case .meal:        "meal"
        case .sleep:       "sleep"
        case .mood:        "mood"
        case .activity:    "activity"
        case .pets:        "pets"
        case .book:        "book"
        case .recipe:      "recipe"
        case .reminder:    "reminder"
        case .appointment: "appointment"
        case .milestone:   "milestone"
        case .media:       "media"
        case .custom(let id): Self.customPrefix + id.uuidString.lowercased()
        }
    }

    init?(rawValue: String) {
        if rawValue.hasPrefix(Self.customPrefix) {
            guard let id = UUID(uuidString: String(rawValue.dropFirst(Self.customPrefix.count))) else { return nil }
            self = .custom(id)
        } else if let type = Self.builtIn.first(where: { $0.rawValue == rawValue }) {
            self = type
        } else {
            return nil
        }
    }

    /// A type this version can't read mustn't cost the note it's on.
    init(from decoder: Decoder) throws {
        self = NoteType(rawValue: try decoder.singleValueContainer().decode(String.self)) ?? .general
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(rawValue)
    }

    // Written out because the ones Swift gives `RawRepresentable` would build
    // two strings to compare two ids.
    static func == (a: NoteType, b: NoteType) -> Bool {
        switch (a, b) {
        case (.custom(let a), .custom(let b)): a == b
        case (.custom, _), (_, .custom): false
        default: a.rawValue == b.rawValue
        }
    }

    func hash(into hasher: inout Hasher) {
        if case .custom(let id) = self { hasher.combine(id) } else { hasher.combine(rawValue) }
    }

    var id: String { rawValue }

    var isCustom: Bool {
        if case .custom = self { return true }
        return false
    }
}

@MainActor
extension NoteType {
    /// The user's own types, then the built-in ones.
    static var all: [NoteType] { NoteTypeStore.shared.noteTypes + builtIn }

    /// The types in `present`, in a fixed order: the user's own, the
    /// built-in ones, then any whose name isn't known yet.
    static func ordered(present: some Sequence<NoteType>) -> [NoteType] {
        let present = Set(present)
        let known = all
        let unknown = present.subtracting(known).sorted { $0.rawValue < $1.rawValue }
        return known.filter(present.contains) + unknown
    }

    /// Types a written note can have. `.media` is only for a photo or video
    /// on its own.
    static var textEditorPickable: [NoteType] { all.filter { $0 != .media } }

    /// The row behind a custom type, once it's known.
    private var custom: CustomNoteType? {
        guard case .custom(let id) = self else { return nil }
        return NoteTypeStore.shared.type(id)
    }

    /// Display title. Sentence case per the design system voice rules.
    var title: String {
        switch self {
        case .general:  return "General"
        case .workout:  return "Workout"
        case .meal:     return "Meal"
        case .sleep:    return "Sleep"
        case .mood:     return "Mood"
        case .activity: return "Activity"
        case .pets:     return "Pets"
        case .book:     return "Book"
        case .recipe:      return "Recipe"
        case .reminder:    return "Reminder"
        case .appointment: return "Appointment"
        case .milestone:   return "Milestone"
        case .media:       return "Media"
        case .custom:      return custom?.name ?? "Note"
        }
    }

    /// Full-saturation pigment — used for small dots, icons, and single-line
    /// accents. Never fill large areas.
    ///
    /// Reads through `NoteTypeStyleStore.shared` so user-set per-type
    /// overrides (Settings → Note Types) propagate everywhere the type's
    /// color is shown. Falls back to `defaultColor` when no override is set
    /// or the stored swatch id has been removed from the palette.
    var color: Color {
        NoteTypeStyleStore.shared.swatch(for: self)?.color() ?? defaultColor
    }

    /// The design-system pigment for this type, ignoring any user override.
    /// Use when you specifically need to show "what's the default" — e.g.,
    /// in the Settings reset preview.
    var defaultColor: Color {
        switch self {
        case .general:  return .DS.warmGray
        case .workout:  return .DS.workout
        case .meal:     return .DS.meal
        case .sleep:    return .DS.sleep
        case .mood:     return .DS.mood
        case .activity: return .DS.activity
        case .pets:     return .DS.blush
        case .book:     return .DS.book
        case .recipe:      return .DS.recipe
        case .reminder:    return .DS.reminder
        case .appointment: return .DS.appointment
        case .milestone:   return .DS.milestone
        case .media:       return .DS.periwinkle
        case .custom:      return custom?.color ?? .DS.warmGray
        }
    }

    /// Muted companion for chip fills and timeline lanes.
    var softColor: Color {
        switch self {
        case .general:  return .DS.taupe
        case .workout:  return .DS.workoutSoft
        case .meal:     return .DS.mealSoft
        case .sleep:    return .DS.sleepSoft
        case .mood:     return .DS.moodSoft
        case .activity: return .DS.activitySoft
        case .pets:     return .DS.blushSoft
        case .book:     return .DS.bookSoft
        case .recipe:      return .DS.recipeSoft
        case .reminder:    return .DS.reminderSoft
        case .appointment: return .DS.appointmentSoft
        case .milestone:   return .DS.milestoneSoft
        case .media:       return .DS.periwinkleSoft
        case .custom:      return custom?.color.opacity(0.18) ?? .DS.taupe
        }
    }

    /// Keep type tints light enough for ink on the board surface.
    static func defaultTintOpacity(for scheme: ColorScheme) -> Double {
        scheme == .dark ? 0.22 : 0.18
    }

    /// SF Symbol name.
    var systemImage: String {
        switch self {
        case .general:  return "note.text"
        case .workout:  return "dumbbell"
        case .meal:     return "fork.knife"
        case .sleep:    return "moon"
        case .mood:     return "heart"
        case .activity: return "figure.walk"
        case .pets:     return "pawprint.fill"
        case .book:     return "book.closed.fill"
        case .recipe:      return "frying.pan.fill"
        case .reminder:    return "bell.fill"
        case .appointment: return "calendar.badge.clock"
        case .milestone:   return "sparkles"
        case .media:       return "photo.on.rectangle"
        case .custom:      return custom?.symbol ?? "note.text"
        }
    }
}
