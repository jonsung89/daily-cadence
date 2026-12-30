import SwiftUI

/// What's being written in the note editor.
///
/// Why this exists: the `NoteEditorScreen` is presented as a sheet, and a
/// stray swipe down or tapping outside the sheet dismisses it instantly.
/// Without a draft cache, half-typed notes vanish on accidental dismiss.
/// This store keeps the in-progress fields alive across editor presentations
/// so the user gets back exactly what they had.
///
/// **Lifecycle**
/// - **Save** — the editor builds a `MockNote`, hands it to `TimelineStore`,
///   then calls `clear()` here. Next presentation starts fresh.
/// - **Cancel** — the user explicitly tapped Cancel; `clear()`. (Cancel is
///   the *intentional* discard path.)
/// - **Background dismiss** (swipe / tap outside) — the editor goes away
///   but `clear()` is *not* called, so the state is restored on the next
///   open. This is the recovery path.
///
/// **Scope**
/// In memory. `DraftStorage` writes it to disk when the app goes to the
/// background, and brings it back if iOS closed the app meanwhile.
///
/// **Why not lift state into `TimelineScreen`** — same effect, but `TimelineScreen`
/// is already a busy view; pulling all editor state up there muddies its
/// responsibility. The singleton keeps the editor's API small (no extra
/// bindings) and makes future persistence (Codable round-trip to UserDefaults
/// or a file) a one-place change.
@Observable
final class NoteDraftStore {
    static let shared = NoteDraftStore()

    /// Title text — plain `String`, styled by `titleStyle`.
    var title: String = ""

    /// **Phase E.5.18 — block-based body.** The note's body is a vertical
    /// list of text-and-media blocks. The editor renders each block as a
    /// dedicated widget (TextEditor for paragraph blocks, image preview
    /// for media blocks) and keeps this list in sync. Save serialises
    /// the list straight into `MockNote.Content.text(title:body:)`.
    ///
    /// The first paragraph block is always present so the editor has a
    /// guaranteed cursor target on a fresh open. Inserting media puts a
    /// new media block after the focused paragraph and a fresh empty
    /// paragraph after the media so the user can continue typing.
    var body: [TextBlock] = [.paragraph()]

    /// Tracks which paragraph block currently has the cursor. Drives
    /// the StyleToolbar's font/color/size targeting + `+image` insertion
    /// position. `nil` means no block is focused (editor just opened or
    /// keyboard dismissed).
    var focusedBlockId: UUID? = nil

    /// Selection state for the focused paragraph block's `TextEditor`.
    /// Reset when focus moves to a different block.
    var messageSelection: AttributedTextSelection = AttributedTextSelection()

    /// Mirrors the StyleToolbar's chip highlight for the message field. The
    /// AttributedString itself is the source of truth for what gets rendered.
    var messageFontId: String? = nil
    var messageColorId: String? = nil

    /// Current font size for the message editor — driven by the
    /// `VerticalSizeSlider`. Defaults to 16pt.
    var messageSize: CGFloat = 16

    /// Per-field title styling (font + color).
    var titleStyle: TextStyle? = nil

    var selectedType: NoteType = .general
    var details = NoteDetails()
    /// The item just added. Its row takes the cursor once it's on screen;
    /// asked any sooner, the request can be lost.
    @ObservationIgnored var itemToFocus: UUID?
    private var suggestedMeal: NoteDetails.Meal?
    private var convertedLegacyList = false

    /// Optional per-note background (color swatch or photo).
    var background: MockNote.Background? = nil

    /// Phase F.0.3 — when set, overrides the editor's default save
    /// timestamp ("selected day, current time-of-day"). Bound to the
    /// editor's date+time picker. Cleared between editor sessions
    /// (the picker re-defaults from `TimelineStore.selectedDate` on open).
    var occurredAt: Date? = nil

    /// Reminder notification offsets (minutes-before-`occurredAt`) for
    /// this draft. Auto-suggested via `ReminderOffsetCascade` when
    /// `occurredAt` is in the future and `userEditedOffsets` is false;
    /// becomes user-managed once they toggle a chip. Empty = the note
    /// won't fire any reminders. Round-trips through `notes.notification_offsets`.
    var notificationOffsets: [Int] = []

    /// Reminder recurrence rule. `nil` = doesn't repeat. Round-trips
    /// through `notes.repeat_rule jsonb`.
    var repeatRule: RepeatRule? = nil

    /// Sticky-intent flag for the offset chips. Once the user manually
    /// toggles any chip (or the draft is populated from a note that
    /// already had non-empty offsets), schedule changes stop
    /// re-suggesting offsets via the cascade — the user's explicit
    /// choice wins. Reset on `clear()` and re-evaluated in `populate(from:)`.
    var userEditedOffsets: Bool = false

    /// Free-form tags for this draft. Stored canonical (lowercased,
    /// hyphen-separated). `TagInput` enforces normalization at the
    /// input boundary so this array stays clean. Round-trips through
    /// `notes.tags text[]`.
    var tags: [String] = []

    /// Auto-suggested tags the user has long-press-dismissed for this
    /// draft. The editor hides any suggestion in this set so the same
    /// not-this-time choice doesn't keep nagging on every keystroke.
    /// Resets on `clear()` / `populate(from:)` — dismissals are per-
    /// editing-session, not persisted.
    var dismissedSuggestedTags: Set<String> = []

    /// Structured exercise log (Beyond-MVP block). The editor's workout
    /// section binds directly into this array; save passes it through to
    /// `MockNote.workoutEntries`.
    var workoutEntries: [WorkoutEntry] = []

    /// Session length in seconds (workout notes), from the start and end
    /// times.
    var workoutDurationSeconds: Int? = nil

    /// The class or activity, like "Hot yoga". See `WorkoutActivity`.
    var workoutActivity: String? = nil
    var workoutEffort: WorkoutEffort? = nil

    /// Goals the user turned on or off for this note. The ones left out
    /// follow the goal's own rules.
    var goals: [UUID: Bool] = [:]

    /// Whether the editor shows the workout page. A note that was logged as a
    /// workout and moved to another type still does, or what's in it would be
    /// saved but invisible.
    var isWorkout: Bool {
        selectedType == .workout || !workoutEntries.isEmpty || workoutActivity != nil
    }

    init() {}

    /// `true` when nothing in the draft differs from a brand-new one, so
    /// there's nothing to resume or to warn about discarding.
    var isEmpty: Bool {
        var empty = NoteDraftStore().snapshot
        if let suggestedMeal {
            empty.type = .meal
            empty.details = NoteDetails(meal: suggestedMeal)
        }
        return snapshot == empty
    }

    /// Everything the user can change, as it would be saved. The editor
    /// takes one when it opens and compares it later to see whether anything
    /// really changed; blank lines and suggested alerts don't count.
    struct Snapshot: Equatable {
        var title: String
        var body: [TextBlock]
        var titleStyle: TextStyle?
        var type: NoteType
        var background: MockNote.Background?
        var occurredAt: Date?
        var notificationOffsets: [Int]
        var repeatRule: RepeatRule?
        var tags: [String]
        var workoutEntries: [WorkoutEntry]
        var workoutDurationSeconds: Int?
        var workoutActivity: String?
        var workoutEffort: WorkoutEffort?
        var details: NoteDetails?
        var goals: [UUID: Bool]
    }

    var snapshot: Snapshot {
        Snapshot(
            title: title.trimmingCharacters(in: .whitespacesAndNewlines),
            body: savedBody,
            titleStyle: titleStyle,
            type: selectedType,
            background: background,
            occurredAt: occurredAt,
            notificationOffsets: userEditedOffsets ? notificationOffsets : [],
            repeatRule: repeatRule,
            tags: tags,
            workoutEntries: savedWorkoutEntries,
            workoutDurationSeconds: savedDuration,
            workoutActivity: workoutActivity,
            workoutEffort: workoutEffort,
            details: details.cleaned,
            goals: goals
        )
    }

    /// Every field as it stands, for `DraftStorage`. Unlike `snapshot` nothing
    /// is tidied up: a set still waiting for its numbers has to come back too.
    struct Contents: Codable, Equatable {
        var title: String
        var body: [TextBlock]
        var titleStyle: TextStyle?
        var type: NoteType
        var background: MockNote.Background?
        var occurredAt: Date?
        var notificationOffsets: [Int]
        var userEditedOffsets: Bool
        var repeatRule: RepeatRule?
        var tags: [String]
        var workoutEntries: [WorkoutEntry]
        var workoutDurationSeconds: Int?
        var workoutActivity: String?
        var workoutEffort: WorkoutEffort?
        var details: NoteDetails? = nil
        var suggestedMeal: NoteDetails.Meal? = nil
        var convertedLegacyList: Bool? = nil
        var goals: [UUID: Bool]? = nil
    }

    var contents: Contents {
        get {
            Contents(
                title: title, body: body, titleStyle: titleStyle, type: selectedType,
                background: background, occurredAt: occurredAt,
                notificationOffsets: notificationOffsets, userEditedOffsets: userEditedOffsets,
                repeatRule: repeatRule, tags: tags, workoutEntries: workoutEntries,
                workoutDurationSeconds: workoutDurationSeconds,
                workoutActivity: workoutActivity, workoutEffort: workoutEffort,
                details: details, suggestedMeal: suggestedMeal,
                convertedLegacyList: convertedLegacyList ? true : nil,
                goals: goals.isEmpty ? nil : goals
            )
        }
        set {
            clear()
            title = newValue.title
            body = newValue.body
            titleStyle = newValue.titleStyle
            selectedType = newValue.type
            background = newValue.background
            occurredAt = newValue.occurredAt
            notificationOffsets = newValue.notificationOffsets
            userEditedOffsets = newValue.userEditedOffsets
            repeatRule = newValue.repeatRule
            tags = newValue.tags
            workoutEntries = newValue.workoutEntries
            workoutDurationSeconds = newValue.workoutDurationSeconds
            workoutActivity = newValue.workoutActivity
            workoutEffort = newValue.workoutEffort
            details = newValue.details ?? NoteDetails()
            suggestedMeal = newValue.suggestedMeal
            convertedLegacyList = newValue.convertedLegacyList ?? false
            goals = newValue.goals ?? [:]
        }
    }

    /// Brings back a new note from an earlier run. Last night's workout
    /// finished this morning still belongs to last night, so a note without
    /// a date of its own gets the one it was started with.
    func restore(_ saved: SavedDraft, calendar: Calendar = .current, now: Date = .now) {
        contents = saved.contents
        if occurredAt == nil, !calendar.isDate(saved.defaultDate, inSameDayAs: now) {
            occurredAt = saved.defaultDate
        }
    }

    // MARK: - Saving

    /// Whether there's enough here to make a note. A title isn't required:
    /// `makeNote` finds one.
    var canSave: Bool {
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !bodyIsEmpty
            || !savedWorkoutEntries.isEmpty
            || workoutActivity != nil
            || hasDetailsToSave
    }

    /// Taking recorded numbers off isn't something to save on its own.
    private var hasDetailsToSave: Bool {
        var saved = savedDetails
        saved?.healthHidden = nil
        return saved?.cleaned != nil
    }

    private var savedDetails: NoteDetails? { details.saved(for: selectedType) }

    var hasChecklist: Bool { details.checklist?.isEmpty == false }

    var autoTitle: String? {
        let saved = savedDetails
        if let title = saved?.autoTitle(for: selectedType) { return title }
        if let checklist = saved?.checklist, saved == NoteDetails(checklist: checklist),
           savedBody.isEmpty, workoutEntries.isEmpty, workoutActivity == nil {
            return "Checklist"
        }
        return nil
    }

    @discardableResult
    func addChecklistItem(after id: UUID? = nil) -> UUID {
        var items = details.checklist ?? []
        let item = NoteDetails.ChecklistItem(text: "")
        let index = id.flatMap { id in items.firstIndex { $0.id == id } }
        items.insert(item, at: index.map { $0 + 1 } ?? items.endIndex)
        details.checklist = items
        itemToFocus = item.id
        return item.id
    }

    func removeChecklistItem(id: UUID) {
        details.checklist?.removeAll { $0.id == id }
        if details.checklist?.isEmpty == true { details.checklist = nil }
    }

    func moveChecklistItem(id: UUID, before target: UUID) {
        guard id != target, var items = details.checklist,
              let from = items.firstIndex(where: { $0.id == id }),
              let destination = items.firstIndex(where: { $0.id == target }) else { return }
        let item = items.remove(at: from)
        items.insert(item, at: from < destination ? destination - 1 : destination)
        details.checklist = items
    }

    /// The note this draft saves as, or `nil` when there's nothing in it.
    /// With `original`, only what the editor edits is replaced; everything
    /// else about the note (its Health import id, the reminder it recurred
    /// from, its pin) stays as it was.
    func makeNote(from original: MockNote? = nil, defaultDate: Date, now: Date = .now) -> MockNote? {
        canSave ? preview(from: original, defaultDate: defaultDate, now: now) : nil
    }

    /// The same note, even while there's nothing in it yet.
    func preview(from original: MockNote? = nil, defaultDate: Date, now: Date = .now) -> MockNote {
        var blocks = savedBody
        let title = resolveTitle(takingFrom: &blocks)

        var note = original ?? MockNote(occurredAt: nil, type: selectedType, content: .text(title: title))
        note.occurredAt = occurredAt ?? original?.occurredAt ?? (original == nil ? defaultDate : nil)
        note.type = selectedType
        note.content = content(title: title, body: blocks, original: original?.content)
        note.details = savedDetails
        // The session the user picked, or the one it already had.
        if let id = note.details?.health?.sessionId { note.healthImportUUID = id }
        note.background = background
        note.titleStyle = titleStyle
        note.notificationOffsets = notificationOffsets
        note.repeatRule = repeatRule
        note.tags = tags
        note.workoutEntries = savedWorkoutEntries
        note.workoutDurationSeconds = savedDuration
        note.workoutActivity = workoutActivity
        note.workoutEffort = workoutEffort

        let isUpcoming = note.occurredAt.map { $0 > now } ?? false
        if original == nil, !isUpcoming, !userEditedOffsets {
            // Suggested for a date the user has since moved off.
            note.notificationOffsets = []
        }
        if let original, isUpcoming, note.occurredAt != original.occurredAt {
            // A done or cancelled reminder moved to a later time is being
            // rescheduled. Left resolved, it would never fire.
            note.completedAt = nil
            note.cancelledAt = nil
        }
        return note
    }

    /// The body without empty paragraphs or stray whitespace at the ends.
    private var savedBody: [TextBlock] {
        body.compactMap { block in
            guard case .paragraph(let text) = block.kind else { return block }
            let trimmed = text.trimmingTrailingAndLeadingWhitespace()
            return trimmed.characters.isEmpty ? nil : TextBlock(id: block.id, kind: .paragraph(trimmed))
        }
    }

    /// An end time equal to the start means there's no length to keep.
    private var savedDuration: Int? {
        workoutDurationSeconds.flatMap { $0 > 0 ? $0 : nil }
    }

    /// The log without blank sets. An exercise with no sets stays: it's
    /// planned, just not done yet.
    private var savedWorkoutEntries: [WorkoutEntry] {
        workoutEntries.map { entry in
            var cleaned = entry
            cleaned.sets = entry.sets.filter { !$0.isEmpty }
            let note = entry.note?.trimmingCharacters(in: .whitespacesAndNewlines)
            cleaned.note = note?.isEmpty == false ? note : nil
            return cleaned
        }
    }

    /// Keep the legacy format when it can hold the edited content.
    private func content(title: String, body: [TextBlock], original: MockNote.Content?) -> MockNote.Content {
        if convertedLegacyList { return .text(title: title, body: body) }
        if body.isEmpty {
            switch original {
            case .stat(_, let value, let sub): return .stat(title: title, value: value, sub: sub)
            case .list(_, let items):          return .list(title: title, items: items)
            case .quote:                       return .quote(text: title)
            default:                           break
            }
        }
        // Keep legacy values when details and a text body are added together.
        var blocks = body
        if savedDetails != nil {
            switch original {
            case .stat(_, let value, let sub):
                let text = [value, sub].compactMap { $0 }.joined(separator: "\n")
                blocks.insert(.paragraph(AttributedString(text)), at: 0)
            case .list(_, let items):
                blocks.insert(contentsOf: items.map { .paragraph(AttributedString($0)) }, at: 0)
            default:
                break
            }
        }
        return .text(title: title, body: blocks)
    }

    /// Use the typed or structured title before taking one from the body.
    private func resolveTitle(takingFrom blocks: inout [TextBlock]) -> String {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        if let autoTitle { return autoTitle }

        if let index = blocks.firstIndex(where: \.isParagraph),
           case .paragraph(var text) = blocks[index].kind {
            let line = String(text.characters.prefix { !$0.isNewline })
            guard line.count <= 80 else {
                let start = line.prefix(60)
                let end = start.lastIndex(of: " ") ?? start.endIndex
                return start[..<end] + "…"
            }
            text.characters.removeFirst(line.count)
            text = text.trimmingTrailingAndLeadingWhitespace()
            if text.characters.isEmpty {
                blocks.remove(at: index)
            } else {
                blocks[index].kind = .paragraph(text)
            }
            return line.trimmingCharacters(in: .whitespaces)
        }
        if let kind = blocks.lazy.compactMap(\.mediaKind).first {
            return kind == .video ? "Video" : "Photo"
        }
        return workoutActivity ?? savedWorkoutEntries.map(\.name).joined(separator: ", ")
    }

    /// True when every block in `body` is an empty paragraph (no media,
    /// no text). Lets `isEmpty` distinguish "fresh draft" from "user
    /// typed something / attached a photo." Phase F.1.0 widened to
    /// internal so `NoteEditorScreen`'s edit-mode dirty-check can read it.
    var bodyIsEmpty: Bool {
        body.allSatisfy { $0.isEmptyParagraph }
    }

    /// Reset the draft to its pristine state — called from Save (the note
    /// was committed to the timeline) and Cancel (intentional discard).
    func clear() {
        title = ""
        body = [.paragraph()]
        focusedBlockId = nil
        messageSelection = AttributedTextSelection()
        messageFontId = nil
        messageColorId = nil
        messageSize = 16
        titleStyle = nil
        selectedType = .general
        details = NoteDetails()
        itemToFocus = nil
        suggestedMeal = nil
        convertedLegacyList = false
        background = nil
        occurredAt = nil
        notificationOffsets = []
        repeatRule = nil
        userEditedOffsets = false
        tags = []
        dismissedSuggestedTags = []
        workoutEntries = []
        workoutDurationSeconds = nil
        workoutActivity = nil
        workoutEffort = nil
        goals = [:]
    }

    /// Starts a fresh draft with the defaults for this entry point.
    func applyPreset(_ preset: NoteDraftPreset) {
        clear()
        selectedType = preset.noteType
        occurredAt = preset.occurredAt
        title = preset.titleSeed ?? ""
        details = preset.details ?? NoteDetails()
        tags = preset.tags ?? []
        if let goal = preset.goalId { goals = [goal: true] }
        if let text = preset.bodyText {
            body = [.paragraph(AttributedString(text))]
        }
        if preset.noteType == .meal, preset.titleSeed == nil, preset.tags == nil, preset.bodyText == nil {
            suggestedMeal = preset.details?.meal
        }
        // Only future-scheduled presets seed reminder offsets; presets
        // without an explicit schedule (Workout) aren't reminders.
        if let occurredAt = preset.occurredAt {
            notificationOffsets = ReminderOffsetCascade.suggested(for: occurredAt)
        }
    }

    func populate(from note: MockNote) {
        clear()
        selectedType = note.type
        details = note.details ?? NoteDetails()
        background = note.background
        titleStyle = note.titleStyle
        occurredAt = note.occurredAt
        notificationOffsets = note.notificationOffsets
        repeatRule = note.repeatRule
        workoutEntries = note.workoutEntries
        workoutDurationSeconds = note.workoutDurationSeconds
        workoutActivity = note.workoutActivity
        workoutEffort = note.workoutEffort
        // Whatever an upcoming note has is the user's choice, including no
        // alerts at all. Only a note without a schedule leaves the cascade
        // free to suggest.
        userEditedOffsets = !note.notificationOffsets.isEmpty
            || (note.occurredAt.map { $0 > .now } ?? false)
        tags = note.tags

        switch note.content {
        case .text(let title, let blocks):
            self.title = title
            // Empty body → leave the default empty paragraph so the
            // user has something to type into.
            self.body = blocks.isEmpty ? [.paragraph()] : blocks
            // `save()` strips empty trailing paragraphs to avoid
            // persisting phantom rows in card rendering — but the
            // editor needs a distinct trailing paragraph for the
            // trailerEditor's binding target whenever the body has
            // media. Re-add one on load so messageEditor and
            // trailerEditor bind to different blocks (otherwise both
            // resolve to the same paragraph and the trailer mirrors
            // the message — duplicate-text bug, regression of E.5.18b).
            ensureMediaParagraphInvariant()
        case .stat(let title, _, _):
            self.title = title
        case .list(let title, let items):
            self.title = title
            // Keep the legacy list if conversion would alter its text or merge two lists.
            if !note.unreadColumns.contains(.structuredData), !hasChecklist, !items.isEmpty,
               items.count <= Int(UInt16.max), items.allSatisfy({
                   !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
               }) {
                convertedLegacyList = true
                details.checklist = items.enumerated().map { index, text in
                    .init(id: MockNote.itemId(noteId: note.id, index: index), text: text)
                }
            }
        case .quote(let text):
            self.title = text
        case .media:
            // Caller filters this out — see TimelineScreen.requestEdit.
            break
        }
        if let autoTitle, title == autoTitle { title = "" }
    }

    // MARK: - Workout entry mutations (Beyond-MVP block)
    //
    // The workout section's rows bind through these helpers so views
    // stay dumb — every mutation funnels through the entry/set id pair
    // and no view holds its own copy of the array.

    /// Appends an exercise entry with one empty starter set (the sets
    /// editor's fields show last-logged values as placeholders; empty
    /// sets are dropped at save).
    func addWorkoutEntry(exercise: Exercise) {
        workoutEntries.append(WorkoutEntry(
            exerciseId: exercise.id,
            name: exercise.name,
            sets: [WorkoutSet()]
        ))
    }

    func removeWorkoutEntry(id: UUID) {
        workoutEntries.removeAll { $0.id == id }
    }

    /// Adds a set to the entry, copying the previous set's values (the
    /// Strong/Hevy "+ Add set repeats your last set" convention).
    func addSet(entryId: UUID) {
        guard let i = workoutEntries.firstIndex(where: { $0.id == entryId }) else { return }
        if let last = workoutEntries[i].sets.last {
            workoutEntries[i].sets.append(WorkoutSet(
                reps: last.reps,
                weightKg: last.weightKg,
                durationSeconds: last.durationSeconds,
                distanceMeters: last.distanceMeters
            ))
        } else {
            workoutEntries[i].sets.append(WorkoutSet())
        }
    }

    /// Adds a copy of one set right below it.
    func duplicateSet(entryId: UUID, setId: UUID) {
        guard let i = workoutEntries.firstIndex(where: { $0.id == entryId }),
              let j = workoutEntries[i].sets.firstIndex(where: { $0.id == setId }) else { return }
        workoutEntries[i].sets.insert(workoutEntries[i].sets[j].copy, at: j + 1)
    }

    func removeSet(entryId: UUID, setId: UUID) {
        guard let i = workoutEntries.firstIndex(where: { $0.id == entryId }) else { return }
        workoutEntries[i].sets.removeAll { $0.id == setId }
    }

    /// In-place mutation of one set — the field bindings' write path.
    func updateSet(entryId: UUID, setId: UUID, _ mutate: (inout WorkoutSet) -> Void) {
        guard let i = workoutEntries.firstIndex(where: { $0.id == entryId }),
              let j = workoutEntries[i].sets.firstIndex(where: { $0.id == setId })
        else { return }
        mutate(&workoutEntries[i].sets[j])
    }

    /// Adds the exercises of a past workout with the same number of sets, all
    /// blank. The old numbers show as a hint instead of being filled in, so a
    /// workout that's cut short doesn't log sets that never happened.
    func repeatWorkout(_ note: MockNote) {
        workoutEntries += note.workoutEntries.map { entry in
            WorkoutEntry(
                exerciseId: entry.exerciseId, name: entry.name,
                sets: entry.sets.isEmpty ? [WorkoutSet()] : entry.sets.map { _ in WorkoutSet() }
            )
        }
        if let activity = note.workoutActivity { setActivity(activity) }
        let name = note.timelineTitle
        if NoteDraftPreset.isWorkoutTitleSeed(title), !NoteDraftPreset.isWorkoutTitleSeed(name) { title = name }
    }

    /// Picks a class, or takes it off with `nil`. The title follows along
    /// until the user writes their own.
    func setActivity(_ name: String?) {
        let current = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if NoteDraftPreset.isWorkoutTitleSeed(current) || current == workoutActivity {
            title = name ?? NoteDraftPreset.workout(now: occurredAt ?? .now).titleSeed ?? ""
        }
        workoutActivity = name
        if name == nil { workoutEffort = nil }
    }

    /// Fills in a whole exercise with last time's sets.
    func useSets(_ sets: [WorkoutSet], entryId: UUID) {
        guard let i = workoutEntries.firstIndex(where: { $0.id == entryId }) else { return }
        workoutEntries[i].sets = sets.map(\.copy)
    }

    func setEntryNote(entryId: UUID, note: String?) {
        guard let i = workoutEntries.firstIndex(where: { $0.id == entryId }) else { return }
        // Kept as typed. Trimming here would eat the space between two words
        // as it's typed; saving trims the ends.
        workoutEntries[i].note = note?.isEmpty == false ? note : nil
    }

    // MARK: - Single-paragraph compatibility bridge
    //
    // Phase E.5.18 introduces the block model, but the existing
    // `NoteEditorScreen` flow operates on a single `message` AttributedString
    // (one big TextEditor). These computed properties bridge between the
    // legacy single-message API and the new block list by reading/writing
    // the first paragraph block. As long as the editor stays single-pane
    // (Phase E.5.18a), this lets us migrate without rewriting the editor in
    // the same round. Phase E.5.18b will replace these uses with proper
    // per-block bindings.

    /// Reads/writes the first paragraph block's text. If the body has no
    /// paragraph blocks (e.g. it starts with a media block), falls back
    /// to a fresh empty paragraph; setting then prepends one.
    var message: AttributedString {
        get {
            for block in body {
                if case .paragraph(let text) = block.kind {
                    return text
                }
            }
            return AttributedString("")
        }
        set {
            for i in body.indices {
                if case .paragraph = body[i].kind {
                    body[i].kind = .paragraph(newValue)
                    return
                }
            }
            // No paragraph block exists — prepend one with the new text.
            body.insert(.paragraph(newValue), at: 0)
        }
    }

    /// Reads/writes the **trailing** paragraph block's text — the
    /// "type after the images" editor (Phase E.5.18a). Only meaningful
    /// when `hasMedia` is true; otherwise this is the same paragraph
    /// as `message` and the editor only renders one TextEditor.
    var trailerMessage: AttributedString {
        get {
            for block in body.reversed() {
                if case .paragraph(let text) = block.kind {
                    return text
                }
            }
            return AttributedString("")
        }
        set {
            for i in body.indices.reversed() {
                if case .paragraph = body[i].kind {
                    body[i].kind = .paragraph(newValue)
                    return
                }
            }
            body.append(.paragraph(newValue))
        }
    }

    /// True when the body contains at least one media block. Drives
    /// whether the editor renders the trailing TextEditor below the
    /// attachments strip — when there's no media, the single message
    /// editor handles all text.
    var hasMedia: Bool {
        body.contains { $0.isMedia }
    }

    // MARK: - Block-list mutation helpers (Phase E.5.18)

    /// Inserts a media block while maintaining the editor's structural
    /// invariant `[firstParagraph, media*, trailingParagraph]` where
    /// **the leading and trailing paragraphs are distinct blocks** —
    /// the messageEditor binds to the first paragraph and the
    /// trailerEditor binds to the last; if they're the same block, both
    /// TextEditors render the same content (duplicate-text bug).
    ///
    /// Phase E.5.18b: the prior implementation only guaranteed a
    /// trailing paragraph. Inserting media into a body that contained a
    /// single typed paragraph would push that paragraph to the trailer
    /// position with NO leading paragraph remaining — causing both
    /// `message.get` and `trailerMessage.get` to return the same block.
    ///
    /// Algorithm:
    /// 1. Ensure body starts with a paragraph (the leading one). If the
    ///    body is empty or starts with media, prepend a fresh paragraph.
    /// 2. Ensure body ends with a paragraph that's NOT the same block as
    ///    the leading one. If the body has only one paragraph (which is
    ///    both first and last), append a fresh trailing paragraph.
    /// 3. Insert the media just before the trailing paragraph.
    ///
    /// Returns the trailing paragraph's id so the caller can move focus
    /// into it after inserting.
    @discardableResult
    func insertMedia(_ payload: MediaPayload, size: MediaBlockSize = .medium) -> UUID {
        let mediaBlock = TextBlock.media(payload, size: size)

        // Step 1 — ensure leading paragraph exists.
        if body.first?.isParagraph != true {
            body.insert(.paragraph(), at: 0)
        }
        let leadingId = body.first!.id

        // Step 2 — ensure trailing paragraph is distinct from leading.
        if body.last?.isParagraph != true || body.last!.id == leadingId {
            body.append(.paragraph())
        }
        let trailingId = body.last!.id

        // Step 3 — insert media just before the trailing paragraph.
        body.insert(mediaBlock, at: body.count - 1)
        return trailingId
    }

    /// Removes the block with the given id. If removing leaves the body
    /// empty, restores a single empty paragraph block so the editor
    /// keeps a cursor target.
    func removeBlock(id: UUID) {
        body.removeAll { $0.id == id }
        mergeUnreachableParagraphs()
        if body.isEmpty {
            body = [.paragraph()]
        }
    }

    /// The editor shows two text fields: one above the photos, and one below
    /// when there are any. This folds every other paragraph into those two,
    /// so no text ends up saved but impossible to see or edit, like the
    /// words under a photo that was just removed.
    private func mergeUnreachableParagraphs() {
        let firstMedia = body.firstIndex(where: \.isMedia) ?? body.endIndex
        body = Self.merged(body[..<firstMedia].filter(\.isParagraph))
            + body.filter(\.isMedia)
            + Self.merged(body[firstMedia...].filter(\.isParagraph))
    }

    private static func merged(_ paragraphs: [TextBlock]) -> [TextBlock] {
        guard var first = paragraphs.first else { return [] }
        var text = AttributedString()
        for case .paragraph(let part) in paragraphs.map(\.kind) where !part.characters.isEmpty {
            if !text.characters.isEmpty { text.append(AttributedString("\n")) }
            text.append(part)
        }
        first.kind = .paragraph(text)
        return [first]
    }

    /// Updates the size preset of a media block. No-op if the id refers
    /// to a paragraph block or doesn't exist.
    func resizeMediaBlock(id: UUID, to newSize: MediaBlockSize) {
        guard let i = body.firstIndex(where: { $0.id == id }) else { return }
        if case .media(let payload, _) = body[i].kind {
            body[i].kind = .media(payload, size: newSize)
        }
    }

    /// Updates a paragraph block's text (used by the editor's per-block
    /// `TextEditor` binding). No-op if the id refers to a media block.
    func updateParagraph(id: UUID, to text: AttributedString) {
        guard let i = body.firstIndex(where: { $0.id == id }) else { return }
        if case .paragraph = body[i].kind {
            body[i].kind = .paragraph(text)
        }
    }

    /// Pads the body so that, when media is present, there's a leading
    /// paragraph AND a distinct trailing paragraph. Mirrors `insertMedia`'s
    /// invariant logic but without inserting media. Used by
    /// `populate(from:)` since `save()` strips empty trailing paragraphs
    /// and the persisted body may have only one paragraph when reloaded
    /// for edit. Without this, `message.get` and `trailerMessage.get`
    /// both resolve to the same paragraph block and the trailerEditor
    /// renders identical text to the messageEditor.
    func ensureMediaParagraphInvariant() {
        mergeUnreachableParagraphs()
        guard hasMedia else { return }
        if body.first?.isParagraph != true {
            body.insert(.paragraph(), at: 0)
        }
        let leadingId = body.first!.id
        if body.last?.isParagraph != true || body.last!.id == leadingId {
            body.append(.paragraph())
        }
    }
}

// MARK: - AttributedString helpers

private extension AttributedString {
    /// Drops leading and trailing whitespace+newline characters, preserving
    /// per-run attributes on surviving characters.
    func trimmingTrailingAndLeadingWhitespace() -> AttributedString {
        var copy = self
        while let first = copy.characters.first,
              first.isWhitespace || first.isNewline {
            copy.characters.removeFirst()
        }
        while let last = copy.characters.last,
              last.isWhitespace || last.isNewline {
            copy.characters.removeLast()
        }
        return copy
    }
}
