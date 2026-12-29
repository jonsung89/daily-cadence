import CryptoKit
import Foundation

/// A stand-in for the real `Note` model (which lands once we wire Supabase).
///
/// Each mock note carries a typed `Content` variant so the Timeline view and
/// the Keep-style card view can both render from a single source — the
/// timeline collapses every variant to title + optional message via
/// `timelineTitle` / `timelineMessage`, while the card view uses the variant
/// directly.
///
/// **Phase E.2 — rich-text message.** The `.text` variant's `message` is an
/// `AttributedString?`. Plain text wraps trivially (`AttributedString("hi")`);
/// the editor mutates per-character runs (font + foreground color) when the
/// user taps chips in the inline `StyleToolbar`. Title is still a `String`
/// — titles read better with uniform styling, and keeping it plain limits
/// the scope of the model migration.
///
/// **Changing a note:** copy it and set the fields you mean to change
/// (`var edited = note; edited.completedAt = .now`). Don't rebuild one through
/// `init` — every field you forget silently resets to its default and is then
/// saved that way.
///
/// `Codable` is for the on-device outbox (`NoteOutbox`), not the server; the
/// wire format lives in `NotesRepository`.
struct MockNote: Identifiable, Hashable, Codable {
    let id: UUID

    /// When this note happened (or is scheduled). Source of truth for both
    /// the `time` display getter and the `notes.occurred_at` column server-
    /// side. **Nullable** — NULL means evergreen (running list, no specific
    /// date; appears in a separate "Notes" surface, not the dated timeline).
    /// Non-NULL past = journal entry, non-NULL future = reminder/todo.
    ///
    /// Phase F.0.3 made this the source of truth (replacing the old
    /// `time: String`) so the editor can stamp arbitrary date+time, the
    /// repository round-trips a real timestamptz, and date-range filtering
    /// for day navigation is simple.
    var occurredAt: Date?

    var type: NoteType
    var content: Content
    /// Optional per-note background. `nil` means "use the default for this
    /// card type" (white surface in NoteCard, type-tinted softColor in KeepCard).
    var background: Background?
    /// Optional styling override for the note's title text (font + color).
    /// `nil` = use the card's default title styling. See `TextStyle`.
    ///
    /// > Title-only — message styling moved to per-character `AttributedString`
    /// > runs in Phase E.2. Mixed runs within a single message can no longer
    /// > be expressed as a single `TextStyle`.
    var titleStyle: TextStyle?

    /// Minutes-before-`occurredAt` that the OS notification center should
    /// fire. Empty = the note is not a reminder. Mirrors the
    /// `notes.notification_offsets int[]` column. The reminder editor
    /// lets the user toggle these chips; the time-horizon cascade in
    /// `ReminderOffsetCascade` seeds reasonable defaults.
    var notificationOffsets: [Int]

    /// Recurrence rule for repeating reminders. `nil` = doesn't repeat
    /// (also implicitly true when this note isn't a reminder at all).
    /// Mirrors the `notes.repeat_rule jsonb` column. Next-occurrence
    /// spawning lands in Chunk 6.
    var repeatRule: RepeatRule?

    /// Free-form tags applied to this note. Mirrors the `notes.tags
    /// text[]` column. Stored in canonical form (lowercased,
    /// hyphen-separated) — `Tag.normalize` is the gatekeeper at every
    /// input site. Schema enforces `cardinality(tags) <= 8` via CHECK.
    /// Searching `#dental` two years from now should surface every
    /// note tagged `dental`, regardless of type.
    var tags: [String]

    /// When the user marked this reminder done. `nil` = still active
    /// (or the note isn't a reminder). Read-only on the iOS side —
    /// dedicated `NotesRepository.markCompleted` PATCH sets it; the
    /// general UPDATE path leaves it untouched.
    var completedAt: Date?

    /// When the user marked this reminder as "didn't happen as
    /// planned." Mutually exclusive with `completedAt` in practice
    /// (the long-press menu surfaces them as separate actions).
    var cancelledAt: Date?

    /// For recurring reminders that spawned a next occurrence, the
    /// previous occurrence's id. Walking the chain backward gives the
    /// longitudinal history ("find last dental visit"). `nil` = the
    /// first occurrence in its chain, or not a recurring reminder.
    var recurredFromId: UUID?

    /// Structured exercise log for workout notes (Beyond-MVP block).
    /// Empty for non-workout notes. Rides alongside the `.text` content
    /// (free text + photos keep working) and round-trips through
    /// `notes.structured_data` as `{"kind": "workout", "entries": [...]}`.
    /// Kept attached even if the user re-types the note away from
    /// `.workout` — switching back restores the log instead of silently
    /// destroying it.
    var workoutEntries: [WorkoutEntry]

    /// Session length in seconds (start = `occurredAt`, end = start +
    /// duration). Rides the workout envelope in `structured_data` as
    /// `duration_s`. `nil` = not tracked for this session.
    var workoutDurationSeconds: Int?

    /// The class or activity, like "Hot yoga", and how hard it felt. Saved
    /// with the workout as `activity` and `effort`.
    var workoutActivity: String?
    var workoutEffort: WorkoutEffort?

    /// Whether there's anything about a workout to show on a card.
    var hasWorkoutDetails: Bool {
        !workoutEntries.isEmpty || workoutActivity != nil || workoutDurationSeconds != nil
    }

    /// Non-nil when this note was auto-imported from an Apple Health
    /// workout session — holds the HK session UUID (lowercased) for
    /// dedupe. Rides `structured_data` as `{"kind": "health_import",
    /// "hk_uuid": ...}`. Cards render a provenance chip; deleting the
    /// note leaves a tombstone row so the session never re-imports.
    var healthImportUUID: String?

    var details: NoteDetails?

    /// An import that has no numbers to show, only where it came from.
    var showsHealthChip: Bool {
        healthImportUUID != nil && details?.health == nil && details?.healthHidden != true
    }

    /// When the user pinned this note. `nil` = not pinned. Mirrors
    /// `notes.pinned_at`; `PinStore` is the live source the cards read.
    var pinnedAt: Date? = nil

    /// Server columns this device couldn't read: a background whose photo
    /// failed to download, or data written by a newer app version. The note
    /// shows without them, and saving it must leave them alone rather than
    /// clear them. See `NotesRepository.NoteRowWrite`.
    var unreadColumns: Set<UnreadColumn> = []

    enum UnreadColumn: String, Codable, Hashable {
        case background, structuredData, repeatRule
    }

    /// Typed content variants. Mirrors the `kind` field in the design
    /// system's `Timeline.jsx` keepItems (`title` / `body` / `stat` / `list`
    /// / `quote`). In production these will be driven by per-type editor
    /// fields on the real `Note` model.
    enum Content: Hashable, Codable {
        /// Title (plain `String`) + a vertical list of body blocks
        /// (paragraphs of rich text and inline media). Phase E.5.18
        /// migrated this from a single `AttributedString?` message to a
        /// `[TextBlock]` body so journal-style mixed text + media notes
        /// can render naturally. Phase E.2's per-character rich-text
        /// (font + color) still applies — it lives on each paragraph
        /// block's AttributedString.
        case text(title: String, body: [TextBlock])
        case stat(title: String, value: String, sub: String? = nil)
        case list(title: String, items: [String])
        case quote(text: String)
        /// Photo or video attachment (Phase E.3). The media fills the card
        /// at its native aspect ratio (clamped); the optional caption shows
        /// below the media and stands in for `timelineMessage`.
        case media(MediaPayload)
    }

    /// Per-note background customization.
    ///
    /// - `.color(swatchId:)` references a swatch by id in `PaletteRepository`.
    ///   Storing the id (not the swatch itself) keeps notes durable across
    ///   palette JSON updates — stale ids gracefully resolve to no background.
    /// - `.image(_:)` carries an `ImageBackground` with the photo bytes and
    ///   user-chosen opacity. Phase D.2.1 ships PhotosPicker integration with
    ///   auto scale-to-fill rendering. Interactive pan/zoom crop is deferred
    ///   to D.2.2.
    enum Background: Hashable, Codable {
        case color(swatchId: String)
        case image(ImageBackground)
    }

    /// Photo-background payload. Stored inline as `Data` for the in-memory
    /// MVP; Phase F+ will swap this to a Supabase Storage URL once we wire
    /// real persistence (the case shape stays the same — `imageData` becomes
    /// "loaded data" backed by a remote fetch).
    struct ImageBackground: Hashable, Codable {
        /// Raw image bytes — JPEG / PNG / HEIC. iOS decodes via `UIImage(data:)`.
        let imageData: Data
        /// 0.0 ... 1.0. The image is rendered over `bg-2` so high opacity
        /// reads "photo on cream", lower opacity reads "subtle texture."
        /// Immutable: `cacheKey` stands for this exact image and opacity, so
        /// a different opacity is a new `ImageBackground` without one.
        let opacity: Double
        /// Phase F.1.2.bgcache — stable identifier used as the
        /// `BackgroundImageCache` key. For server-fetched backgrounds
        /// this is the `backgrounds.id.uuidString` (immutable per row).
        /// `nil` for client-side images that haven't been uploaded yet
        /// (editor preview before save) — those bypass the cache and
        /// render via direct decode each time. Once the note is saved
        /// + refetched, the populated `cacheKey` enables zero-decode
        /// re-renders.
        let cacheKey: String?

        init(imageData: Data, opacity: Double = 1.0, cacheKey: String? = nil) {
            self.imageData = imageData
            self.opacity = max(0, min(1, opacity))
            self.cacheKey = cacheKey
        }

        /// The saved `backgrounds` row this image and opacity came from, or
        /// `nil` when it's new and still has to be uploaded.
        var savedRowId: UUID? { cacheKey.flatMap(UUID.init(uuidString:)) }
    }

    /// Builds the next occurrence of a recurring reminder per the
    /// note's `repeatRule`. Returns `nil` for non-reminder notes,
    /// notes without a `repeatRule`, or notes without an `occurredAt`.
    ///
    /// Pure — no I/O. `TimelineStore.markCompleted` persists the result.
    /// Spec §4.4 — content fields copied, `occurredAt` advanced by the
    /// rule, resolution fields cleared, `recurredFromId` set to this
    /// note's id. Two refinements on the original "advance once":
    ///
    /// - A reminder finished late advances until it's in the future. A
    ///   daily reminder due Monday and ticked off Thursday would
    ///   otherwise spawn Tuesday's — already past, so it never fires and
    ///   the series quietly ends.
    /// - The id is derived from this note's id, so done → undo → done
    ///   lands on the same row instead of creating a second series.
    ///
    /// A logged workout isn't copied: those sets were performed once, and
    /// carrying them forward would count them twice in exercise charts.
    func nextOccurrence(calendar: Calendar = .current, now: Date = .now) -> MockNote? {
        guard let rule = repeatRule, let occurredAt else { return nil }
        var next = MockNote(
            id: Self.nextOccurrenceId(for: id),
            occurredAt: rule.nextOccurrence(after: occurredAt, notBefore: now, calendar: calendar),
            type: type,
            content: content,
            background: background,
            titleStyle: titleStyle,
            notificationOffsets: notificationOffsets,
            repeatRule: rule.carriedForward(from: occurredAt, calendar: calendar),
            tags: tags,
            recurredFromId: id
        )
        next.unreadColumns = unreadColumns
        // Planned exercises carry over; the performed sets don't.
        next.workoutEntries = workoutEntries.map { entry in
            var planned = entry
            planned.sets = []
            return planned
        }
        // Same class next time, but how hard it felt isn't known yet.
        next.workoutActivity = workoutActivity
        var repeatedDetails = details?.resetForRepeat
        repeatedDetails?.bookStatus = nil
        next.details = repeatedDetails?.cleaned
        return next
    }

    /// Stable id for the occurrence that follows `id`: the same input always
    /// gives the same output, on every device.
    static func nextOccurrenceId(for id: UUID) -> UUID {
        let digest = SHA256.hash(data: Data("next-occurrence:\(id.uuidString.lowercased())".utf8))
        var b = Array(digest.prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50  // version 5 (name-based)
        b[8] = (b[8] & 0x3F) | 0x80  // RFC 4122 variant
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
                           b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    /// Stable identity for a stored item that didn't have its own id.
    static func itemId(noteId: UUID, index: Int) -> UUID {
        var bytes = noteId.uuid
        bytes.14 ^= UInt8(truncatingIfNeeded: (index + 1) >> 8)
        bytes.15 ^= UInt8(truncatingIfNeeded: index + 1)
        return UUID(uuid: bytes)
    }

    init(
        id: UUID = UUID(),
        occurredAt: Date?,
        type: NoteType,
        content: Content,
        background: Background? = nil,
        titleStyle: TextStyle? = nil,
        notificationOffsets: [Int] = [],
        repeatRule: RepeatRule? = nil,
        tags: [String] = [],
        completedAt: Date? = nil,
        cancelledAt: Date? = nil,
        recurredFromId: UUID? = nil,
        workoutEntries: [WorkoutEntry] = [],
        workoutDurationSeconds: Int? = nil,
        workoutActivity: String? = nil,
        workoutEffort: WorkoutEffort? = nil,
        healthImportUUID: String? = nil,
        details: NoteDetails? = nil
    ) {
        self.id = id
        self.occurredAt = occurredAt
        self.type = type
        self.content = content
        self.background = background
        // Collapse "TextStyle with no overrides" to nil so empty styling
        // doesn't leak into persistence later.
        self.titleStyle = (titleStyle?.isEmpty ?? true) ? nil : titleStyle
        self.notificationOffsets = notificationOffsets
        self.repeatRule = repeatRule
        self.tags = tags
        self.completedAt = completedAt
        self.cancelledAt = cancelledAt
        self.recurredFromId = recurredFromId
        self.workoutEntries = workoutEntries
        self.workoutDurationSeconds = workoutDurationSeconds
        self.workoutActivity = workoutActivity
        self.workoutEffort = workoutEffort
        self.healthImportUUID = healthImportUUID
        self.details = details
    }

    /// Display string for the timeline rail's left column. Locale-aware
    /// `h:mm a` format derived from `occurredAt`. Evergreen notes return
    /// `"—"` (which UI surfaces filter to a separate "Notes" surface, but
    /// fallback rendering on the dated timeline stays graceful).
    var time: String {
        guard let occurredAt else { return "—" }
        return occurredAt.formatted(.dateTime.hour(.defaultDigits(amPM: .abbreviated)).minute())
    }

    // MARK: - Background resolution

    /// Resolves the configured background to a concrete `Swatch`, or returns
    /// `nil` if no swatch background is set (or the stored id has been
    /// removed from the palette since this note was authored).
    var backgroundSwatch: Swatch? {
        guard let background, case .color(let swatchId) = background else { return nil }
        return PaletteRepository.shared.swatch(id: swatchId)
    }

    /// Resolves to the image-background payload, or `nil` if no image is set.
    var backgroundImage: ImageBackground? {
        guard let background, case .image(let img) = background else { return nil }
        return img
    }

    /// One-step resolution to the renderable background style. This is what
    /// `NoteCard` / `KeepCard` consume — they don't know about
    /// `MockNote.Background`, only `NoteBackgroundStyle`. Stale swatch ids
    /// degrade to `.none` so cards fall back to their default surface.
    var resolvedBackgroundStyle: NoteBackgroundStyle {
        guard let background else { return .none }
        switch background {
        case .color(let swatchId):
            if let swatch = PaletteRepository.shared.swatch(id: swatchId) {
                return .color(swatch)
            }
            return .none
        case .image(let img):
            return .image(data: img.imageData, opacity: img.opacity, cacheKey: img.cacheKey)
        }
    }

    // MARK: - Timeline-view degradation
    //
    // The timeline is a simpler presentation: title + optional secondary
    // line. Map each content variant to those two slots.

    var timelineTitle: String {
        switch content {
        case .text(let title, _):     return title
        case .stat(let title, _, _):  return title
        case .list(let title, _):     return title
        case .quote(let text):        return "\u{201C}\(text)\u{201D}"
        case .media(let media):       return media.caption ?? (media.kind == .video ? "Video" : "Photo")
        }
    }

    /// Secondary line for the timeline view. Returns `AttributedString?` so
    /// rich-text messages keep their per-run styling when collapsed onto the
    /// timeline; the synthesized lines for stat/list variants wrap plain
    /// strings (no attributes), which `Text(_: AttributedString)` renders the
    /// same as a normal `Text(_: String)`.
    ///
    /// **Phase E.5.18 — block-aware.** For `.text` content, this collapses
    /// the body's paragraph blocks into a single AttributedString
    /// (separated by spaces). Inline media blocks are skipped — Timeline's
    /// `NoteCard` doesn't render the inline images for text notes; the
    /// full block layout is for the Board / Cards view.
    var timelineMessage: AttributedString? {
        switch content {
        case .text(_, let body):
            return Self.flattenParagraphs(body)
        case .stat(_, let value, let sub):
            if let sub { return AttributedString("\(value) · \(sub)") }
            return AttributedString(value)
        case .list(_, let items):
            return AttributedString(items.joined(separator: " · "))
        case .quote:
            return nil
        case .media:
            // Media notes don't synthesize a secondary line on the timeline
            // — `timelineTitle` already carries the caption (or
            // "Photo"/"Video"), and the actual media renders inside the card.
            return nil
        }
    }

    /// Concatenates every paragraph block's AttributedString into one,
    /// separated by a single space (so multi-paragraph notes read as a
    /// single line on the dense timeline rail). Returns nil when the
    /// body has no non-empty paragraphs.
    private static func flattenParagraphs(_ body: [TextBlock]) -> AttributedString? {
        var combined = AttributedString("")
        var didAppend = false
        for block in body {
            guard case .paragraph(let text) = block.kind, !text.characters.isEmpty else {
                continue
            }
            if didAppend {
                combined.append(AttributedString(" "))
            }
            combined.append(text)
            didAppend = true
        }
        return didAppend ? combined : nil
    }

    /// Inline media blocks for the `.text` body (Phase E.5.18). Used by
    /// the Board card scaffold to render the block list. Empty for
    /// non-text content variants.
    var textBodyBlocks: [TextBlock] {
        if case .text(_, let body) = content { return body }
        return []
    }

    /// Convenience accessor for the media payload, when this note is one.
    var mediaPayload: MediaPayload? {
        if case .media(let m) = content { return m }
        return nil
    }

    /// High-level note kind — distinct from `NoteType` (which is the
    /// semantic *category*: workout / meal / mood / etc.). `Kind` answers
    /// "what scaffold should render this card?" — text scaffolding (head +
    /// title + content) vs full-bleed media (asset fills the card).
    ///
    /// Phase E.3 → E.4: introduced when we made photo/video notes render
    /// without the type-chip head, since media cards already carry their
    /// own visual identity (the photo/video itself) and the head label
    /// added clutter without adding info.
    enum Kind: String, Hashable {
        case text
        case photo
        case video
    }

    var kind: Kind {
        switch content {
        case .media(let m):
            return m.kind == .video ? .video : .photo
        default:
            return .text
        }
    }

    /// True when the card scaffold should be the bleed-to-edge media
    /// layout (no type-chip head, no padding around the asset).
    var isMediaNote: Bool { kind != .text }
}

// MARK: - Backward-compat constructors

extension MockNote.Content {
    /// Convenience for the common one-paragraph case (Phase E.5.18).
    /// Wraps the message into a single `.paragraph` block. Lets seed
    /// data, tests, and editor save paths that pre-date the block model
    /// keep their `text(title:message:)` call shape unchanged.
    static func text(title: String, message: AttributedString? = nil) -> Self {
        let blocks: [TextBlock]
        if let message, !message.characters.isEmpty {
            blocks = [.paragraph(message)]
        } else {
            blocks = []
        }
        return .text(title: title, body: blocks)
    }
}

enum MockNotes {
    /// Today's local-day Date at the given hour+minute. Used by sample +
    /// skeleton seeds so they always look "current" regardless of when the
    /// app launches (or when previews render).
    static func todayAt(_ hour: Int, _ minute: Int) -> Date {
        Calendar.current.date(
            bySettingHour: hour, minute: minute, second: 0, of: .now
        ) ?? .now
    }

    /// A realistic sample day spanning the default note types and the
    /// four card-content variants. **Phase E.5.21 — reset to type-default
    /// styling.** Cards display with their type's default tint (no
    /// custom backgrounds, no per-note title styles), so the seed reads
    /// as a "what does the app look like out of the box" baseline. Demo
    /// notes for custom backgrounds / per-note text styling can be added
    /// to a debug menu when we want to showcase those features.
    static let today: [MockNote] = [
        MockNote(
            occurredAt: todayAt(6, 45),
            type: .sleep,
            content: .stat(title: "Slept", value: "7h 14m", sub: "Woke once around 3am")
        ),
        MockNote(
            occurredAt: todayAt(7, 32),
            type: .workout,
            content: .text(
                title: "Easy run · 35 min",
                message: AttributedString("Felt strong. Legs tight early on. Sunrise over the reservoir, cool air.")
            )
        ),
        MockNote(
            occurredAt: todayAt(8, 30),
            type: .meal,
            content: .list(title: "Breakfast", items: ["Oatmeal", "Blueberries", "Coffee"])
        ),
        MockNote(
            occurredAt: todayAt(10, 5),
            type: .mood,
            content: .text(title: "Focused")
        ),
        MockNote(
            occurredAt: todayAt(12, 40),
            type: .meal,
            content: .text(title: "Lunch", message: AttributedString("Grain bowl, salmon, greens, tahini."))
        ),
        MockNote(
            occurredAt: todayAt(15, 15),
            type: .activity,
            content: .text(title: "Walk · 2.3 mi", message: AttributedString("Park loop with a podcast."))
        ),
        MockNote(
            occurredAt: todayAt(18, 20),
            type: .mood,
            content: .quote(text: "Noticed I'm less anxious on running days.")
        ),
        MockNote(
            occurredAt: todayAt(21, 30),
            type: .mood,
            content: .text(title: "Wound down easy", message: AttributedString("Read a few chapters. Early bedtime."))
        ),
        MockNote(
            occurredAt: todayAt(22, 2),
            type: .sleep,
            content: .text(title: "Lights out", message: AttributedString("Planning 7h again."))
        ),
    ]
}

// MARK: - Inline-media demo helper (Phase E.5.18)

extension MockNotes {
    /// Builds a sample text note that exercises the new block-based body
    /// (paragraph → inline image → paragraph). Not added to `today` by
    /// default — Jon can opt in from a debug menu or use this in
    /// previews. Kept here rather than in the seed list so a TestFlight
    /// build for Jon's wife doesn't ship a synthetic-looking demo card.
    static func inlineMediaDemo(payload: MediaPayload, size: MediaBlockSize = .medium) -> MockNote {
        MockNote(
            occurredAt: todayAt(8, 15),
            type: .workout,
            content: .text(title: "Morning run", body: [
                .paragraph(AttributedString("Felt strong this morning, sun was just over the trees.")),
                .media(payload, size: size),
                .paragraph(AttributedString("Cooled down with a slow loop around the block.")),
            ])
        )
    }
}
