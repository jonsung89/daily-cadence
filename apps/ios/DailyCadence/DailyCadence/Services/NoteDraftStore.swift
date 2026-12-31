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

    /// Text and photos from top to bottom. There's text at both ends and
    /// between photo groups, empty if need be, so there's always somewhere to
    /// type. See `tidyBody`.
    var body: [TextBlock] = [.paragraph()]

    /// What to write in an empty title and the empty lines of a note started
    /// from an idea. Shown, never saved.
    var prompts: Prompts?

    struct Prompts: Codable, Hashable {
        var title: String?
        /// For the first text, one per line.
        var lines: [String] = []
        /// How the first words typed look.
        var look: RichText.Look?
        /// For the first photos added.
        var photoLayout: MediaPlacement.Layout?
    }

    /// Per-field title styling (font + color).
    var titleStyle: TextStyle? = nil

    var selectedType: NoteType = .general
    var details = NoteDetails()
    private var suggestedMeal: NoteDetails.Meal?
    /// A note of the old list kind has its items in the body now.
    private var movedList = false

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
        var prompts: Prompts? = nil
        var movedList: Bool? = nil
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
                prompts: prompts, movedList: movedList ? true : nil,
                goals: goals.isEmpty ? nil : goals
            )
        }
        set {
            clear()
            title = newValue.title
            body = newValue.body
            titleStyle = newValue.titleStyle
            // The type may have been removed since this was written.
            selectedType = NoteTypeStore.shared.current(newValue.type)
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
            prompts = newValue.prompts
            movedList = newValue.movedList ?? false
            goals = newValue.goals ?? [:]
            moveChecklistIntoBody()
            tidyBody()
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

    var autoTitle: String? {
        if let title = savedDetails?.autoTitle(for: selectedType) { return title }
        // Taking the first item for the title would leave it out of the list.
        switch savedBody.first?.text?.lines.first?.kind {
        case .check: return "Checklist"
        case .bullet, .number: return "List"
        default: return nil
        }
    }

    /// Checklists used to be kept apart from the text. Now an item is a line
    /// of it.
    private func moveChecklistIntoBody() {
        guard let items = details.checklist else { return }
        details.checklist = nil
        appendList(items.map { ($0.text, RichText.Line(kind: .check, isChecked: $0.isDone)) }, id: items.first?.id)
    }

    /// The same list has to get the same block id each time, or opening the
    /// note would count as a change.
    private func appendList(_ items: [(text: String, line: RichText.Line)], id: UUID?) {
        guard !items.isEmpty else { return }
        body.append(TextBlock(id: id ?? UUID(), kind: .paragraph(RichText(items: items))))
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
            guard let text = block.text?.trimmed else { return block }
            return text.isEmpty ? nil : TextBlock(id: block.id, kind: .paragraph(text))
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
        if body.isEmpty {
            switch original {
            case .stat(_, let value, let sub): return .stat(title: title, value: value, sub: sub)
            case .list(_, let items) where !movedList: return .list(title: title, items: items)
            case .quote:                       return .quote(text: title)
            default:                           break
            }
        }
        // Older kinds of note have no room for text, so their values join it.
        // A list's items are in the body already.
        var blocks = body
        if case .stat(_, let value, let sub) = original {
            blocks.insert(.paragraph(RichText([value, sub].compactMap(\.self).joined(separator: "\n"))), at: 0)
        }
        // A list too unusual to turn into checkboxes was left as it is.
        if case .list(_, let items) = original, !movedList {
            blocks.insert(.paragraph(RichText(items: items.map { ($0, RichText.Line(kind: .bullet)) })), at: 0)
        }
        return .text(title: title, body: blocks)
    }

    /// Use the typed or structured title before taking one from the body.
    private func resolveTitle(takingFrom blocks: inout [TextBlock]) -> String {
        let typed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        if let autoTitle { return autoTitle }

        if let index = blocks.firstIndex(where: \.isParagraph),
           let text = blocks[index].text {
            let line = String(text.text.prefix { $0 != "\n" })
            // A title would lose the styles, or cut the paragraph short.
            guard line.count <= 80, text.slice(NSRange(location: 0, length: line.utf16.count)).isPlain else { return "" }
            let start = line.utf16.count + 1
            let rest = text.slice(NSRange(location: start, length: max(0, text.length - start))).trimmed
            if rest.isEmpty {
                blocks.remove(at: index)
            } else {
                blocks[index].kind = .paragraph(rest)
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
        body.allSatisfy { $0.text?.isBlank == true }
    }

    /// Reset the draft to its pristine state — called from Save (the note
    /// was committed to the timeline) and Cancel (intentional discard).
    func clear() {
        title = ""
        body = [.paragraph()]
        titleStyle = nil
        selectedType = .general
        details = NoteDetails()
        suggestedMeal = nil
        prompts = nil
        movedList = false
        past = []
        future = []
        lastTyping = nil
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
        repeatRule = preset.repeatRule
        title = preset.titleSeed ?? ""
        details = preset.details ?? NoteDetails()
        tags = preset.tags ?? []
        if let goal = preset.goalId { goals = [goal: true] }
        if let look = preset.look {
            body = look.body
            background = look.background
            titleStyle = look.titleStyle
            prompts = look.prompts
        }
        moveChecklistIntoBody()
        tidyBody()
        if preset.noteType == .meal, preset.titleSeed == nil, preset.tags == nil, preset.look == nil {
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
            body = blocks
        case .stat(let title, _, _):
            self.title = title
        case .list(let title, let items):
            self.title = title
            // Keep the legacy list if conversion would alter its text or merge two lists.
            if !note.unreadColumns.contains(.structuredData), details.checklist == nil, !items.isEmpty,
               items.count <= Int(UInt16.max), items.allSatisfy({
                   !$0.isEmpty && $0 == $0.trimmingCharacters(in: .whitespacesAndNewlines)
               }) {
                movedList = true
                body = []
                appendList(items.map { ($0, RichText.Line(kind: .check)) }, id: MockNote.itemId(noteId: note.id, index: 0))
            }
        case .quote(let text):
            self.title = text
        case .media:
            // Caller filters this out — see TimelineScreen.requestEdit.
            break
        }
        moveChecklistIntoBody()
        tidyBody()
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

    // MARK: - Body

    var hasMedia: Bool { body.contains(where: \.isMedia) }

    /// Where the cursor is.
    struct Position: Equatable {
        var block: UUID
        /// In UTF-16 units.
        var offset: Int
    }

    /// Keeps the first line as the title and puts the rest at the start of
    /// the text. Returns that text's id.
    @discardableResult
    func breakTitle(_ typed: String) -> UUID? {
        let parts = typed.split(maxSplits: 1, omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        title = parts.first.map(String.init) ?? ""
        guard let block = body.first(where: \.isParagraph) else { return nil }
        if parts.count > 1, !parts[1].isEmpty {
            var text = RichText(String(parts[1]))
            if let old = block.text, !(old.isEmpty && old.lines.count <= 1) { text.append(old) }
            setText(text, of: block.id)
        }
        return block.id
    }

    func setText(_ text: RichText, of id: UUID) {
        guard let index = body.firstIndex(where: { $0.id == id }), body[index].isParagraph else { return }
        body[index].kind = .paragraph(text)
    }

    /// Puts photos and videos after the line the cursor is on, or at the end.
    /// Several are laid out together. Returns the text below them.
    @discardableResult
    func insertMedia(
        _ payloads: [MediaPayload], size: MediaBlockSize = .medium,
        layout: MediaPlacement.Layout? = nil, at position: Position? = nil
    ) -> UUID {
        let layout = layout ?? (hasMedia ? nil : prompts?.photoLayout)
        let placement = payloads.count > 1 || layout != nil
            ? MediaPlacement(group: UUID(), layout: layout ?? .grid) : nil
        let blocks = payloads.map { TextBlock.media($0, size: size, placement: placement) }
        guard let index = body.firstIndex(where: { $0.id == position?.block && $0.isParagraph })
                ?? body.lastIndex(where: \.isParagraph), let text = body[index].text else {
            body += blocks
            tidyBody()
            return body[body.count - 1].id
        }
        // Splitting inside a line would cut a sentence in two.
        let offset = position.map(\.offset) ?? text.length
        let lineEnd = text.lineRanges.first { $0.upperBound >= offset }?.upperBound ?? text.length
        // Nothing below is a plain line, not one more item of a list.
        let below = TextBlock.paragraph(lineEnd < text.length
            ? text.slice(NSRange(location: lineEnd + 1, length: text.length - lineEnd - 1)) : RichText())
        body[index].kind = .paragraph(text.slice(NSRange(location: 0, length: lineEnd)))
        body.insert(contentsOf: blocks + [below], at: index + 1)
        tidyBody()
        return below.id
    }

    @discardableResult
    func insertMedia(_ payload: MediaPayload, size: MediaBlockSize = .medium) -> UUID {
        insertMedia([payload], size: size)
    }

    /// The photos laid out together with this one, itself included.
    func mediaGroup(of id: UUID) -> [TextBlock] {
        for case .media(let group) in body.segments(wrapsText: false) where group.blocks.contains(where: { $0.id == id }) {
            return group.blocks
        }
        return []
    }

    func placement(of id: UUID) -> MediaPlacement {
        body.first { $0.id == id }?.placement ?? MediaPlacement(layout: .full)
    }

    /// Adds photos to the end of a group.
    func addMedia(_ payloads: [MediaPayload], toGroupOf id: UUID) {
        let group = mediaGroup(of: id)
        guard let last = group.last, let index = body.firstIndex(where: { $0.id == last.id }),
              case .media(_, let size) = last.kind else { return }
        var placement = last.placement ?? MediaPlacement(layout: .grid)
        placement.group = placement.group ?? UUID()
        body.insert(contentsOf: payloads.map { .media($0, size: size, placement: placement) }, at: index + 1)
        for block in group { setPlacement(placement, of: block.id) }
    }

    /// Changes the layout of a photo and the ones laid out with it.
    func setLayout(_ layout: MediaPlacement.Layout, side: MediaPlacement.Side? = nil, forGroupOf id: UUID) {
        // Full width starts out as wide as the note.
        if layout == .full, placement(of: id).layout != .full { setSize(.large, forGroupOf: id) }
        for block in mediaGroup(of: id) {
            var placement = block.placement ?? MediaPlacement(layout: layout)
            placement.group = placement.group ?? UUID()
            placement.layout = layout
            placement.side = layout == .wrap ? side ?? placement.side ?? .right : nil
            setPlacement(placement, of: block.id)
        }
    }

    func setSize(_ size: MediaBlockSize, forGroupOf id: UUID) {
        for block in mediaGroup(of: id) { resizeMediaBlock(id: block.id, to: size) }
    }

    /// Moves a photo to another place among the ones it's laid out with.
    func moveMedia(id: UUID, to place: Int) {
        let group = mediaGroup(of: id)
        guard let first = group.first, let start = body.firstIndex(where: { $0.id == first.id }),
              let from = group.firstIndex(where: { $0.id == id }), group.indices.contains(place) else { return }
        body.insert(body.remove(at: start + from), at: start + place)
    }

    func resizeMediaBlock(id: UUID, to newSize: MediaBlockSize) {
        guard let index = body.firstIndex(where: { $0.id == id }), let payload = body[index].media else { return }
        body[index].kind = .media(payload, size: newSize)
    }

    /// Puts another photo in its place, such as a cropped one.
    func replaceMedia(id: UUID, with payload: MediaPayload) {
        guard let index = body.firstIndex(where: { $0.id == id }), case .media(_, let size) = body[index].kind else { return }
        body[index].kind = .media(payload, size: size)
    }

    private func setPlacement(_ placement: MediaPlacement, of id: UUID) {
        guard let index = body.firstIndex(where: { $0.id == id }) else { return }
        body[index].placement = placement
    }

    /// The text around it becomes one again.
    func removeBlock(id: UUID) {
        body.removeAll { $0.id == id }
        tidyBody()
    }

    /// Joins texts that ended up next to each other, and puts an empty one
    /// wherever photos would leave nowhere to type.
    func tidyBody() {
        var tidy: [TextBlock] = []
        for block in body {
            guard let last = tidy.last else {
                if !block.isParagraph { tidy.append(.paragraph()) }
                tidy.append(block)
                continue
            }
            if let text = block.text, var joined = last.text {
                joined.append(text)
                tidy[tidy.count - 1].kind = .paragraph(joined)
            } else {
                let isNewGroup = block.isMedia && last.isMedia && block.placement?.group != last.placement?.group
                if isNewGroup { tidy.append(.paragraph()) }
                tidy.append(block)
            }
        }
        if tidy.last?.isParagraph != true { tidy.append(.paragraph()) }
        body = tidy
    }

    // MARK: - Undo

    private struct Step {
        var title: String
        var titleStyle: TextStyle?
        var body: [TextBlock]
        var background: MockNote.Background?
    }

    private var past: [Step] = []
    private var future: [Step] = []
    @ObservationIgnored private var lastTyping: (field: AnyHashable, at: Date)?

    private var step: Step {
        get { Step(title: title, titleStyle: titleStyle, body: body, background: background) }
        set {
            title = newValue.title
            titleStyle = newValue.titleStyle
            body = newValue.body
            background = newValue.background
        }
    }

    var canUndo: Bool { !past.isEmpty }
    var canRedo: Bool { !future.isEmpty }

    /// Call right before changing the title, the body or the background.
    /// Letters typed without a pause in the same `field` undo together.
    func willChange(typingIn field: AnyHashable? = nil, now: Date = .now) {
        defer { lastTyping = field.map { ($0, now) } }
        if let field, let lastTyping, lastTyping.field == field, now.timeIntervalSince(lastTyping.at) < 1.5 { return }
        past.append(step)
        if past.count > 100 { past.removeFirst() }
        future = []
    }

    func undo() {
        guard let last = past.popLast() else { return }
        future.append(step)
        step = last
        lastTyping = nil
    }

    func redo() {
        guard let next = future.popLast() else { return }
        past.append(step)
        step = next
        lastTyping = nil
    }
}
