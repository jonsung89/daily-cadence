import Foundation
import OSLog
import Supabase

/// CRUD against the `notes` table for the signed-in user.
///
/// Phase F.0.2 scope:
/// - **Round-trips:** title, body (paragraph blocks as plain text), structured_data
///   for `.stat` / `.list` / `.quote`, occurred_at, title_style, type via slug-keyed
///   `note_types` cache.
/// - **Client-only (not yet persisted):** media notes (need Storage upload pipeline),
///   image backgrounds, swatch backgrounds (need Storage + backgrounds-library work),
///   AttributedString per-run styling (needs the Phase E.2 polish to introduce
///   `fontId` / `colorId` AttributedStringKeys for round-trip).
/// - **Soft delete:** `updateStatus(noteId:_:)` sets or clears `deleted_at`.
///
/// All methods accept the user's UUID rather than reading `AuthStore` directly so
/// the repository stays a pure persistence layer (easier to test, no implicit
/// global dependency at the call site).
enum NotesRepositoryError: Error, LocalizedError {
    case authNotReady
    case unknownNoteTypeSlug(String)
    case mediaMissing

    var errorDescription: String? {
        switch self {
        case .authNotReady:                 return "Auth not ready"
        case .unknownNoteTypeSlug(let s):   return "Unknown note type slug '\(s)'"
        case .mediaMissing:                 return "A photo or video in this note has no data to upload"
        }
    }
}

final class NotesRepository {
    static let shared = NotesRepository()

    private let log = Logger(subsystem: "com.jonsung.DailyCadence", category: "NotesRepository")

    /// Cached `slug → id` and `id → slug` for the built-in `note_types`. The
    /// migrations seed them with stable slugs that match `NoteType.rawValue`,
    /// so this loads once and stays valid for the session. The user's own are
    /// known by their id and don't need it.
    private var noteTypeIdBySlug: [String: UUID] = [:]
    private var noteTypeSlugById: [UUID: String] = [:]
    private var typesLoaded = false

    /// Injectable so tests can run the real request code against a stubbed
    /// network. A closure, so creating the repository doesn't touch config.
    private let makeClient: () -> SupabaseClient
    private lazy var client = makeClient()

    private let mediaStorage: any MediaStorage
    private let backgroundStorage: any MediaStorage

    init(
        client: @escaping @autoclosure () -> SupabaseClient = AppSupabase.client,
        mediaStorage: any MediaStorage = MediaStorageProvider.current,
        backgroundStorage: any MediaStorage = MediaStorageProvider.backgrounds
    ) {
        makeClient = client
        self.mediaStorage = mediaStorage
        self.backgroundStorage = backgroundStorage
    }

    // MARK: - Public CRUD

    /// All non-deleted notes for the user whose `occurred_at` falls within
    /// the local-calendar day containing `day`. Returned oldest first.
    /// Evergreen notes (`occurred_at IS NULL`) are excluded — they live in
    /// a separate "Notes" surface (Phase F+).
    ///
    /// `day` is interpreted in `Calendar.current` (the user's locale +
    /// timezone). Day bounds become `[startOfDay, startOfNextDay)` ISO
    /// timestamps that get sent over the wire as full timestamptz values,
    /// so the server-side comparison matches what the user perceives as
    /// "that day" regardless of where they're physically located.
    ///
    func fetchForDay(userId: UUID, day: Date) async throws -> [MockNote] {
        try await ensureNoteTypesLoaded()
        let cal = Calendar.current
        let startOfDay = cal.startOfDay(for: day)
        let startOfNext = cal.date(byAdding: .day, value: 1, to: startOfDay) ?? day
        let rows: [NoteRow] = try await client
            .from("notes")
            .select()
            .eq("user_id", value: userId)
            .is("deleted_at", value: nil)
            .gte("occurred_at", value: startOfDay)
            .lt("occurred_at", value: startOfNext)
            .order("occurred_at", ascending: true)
            // The SDK retries reads for about seven seconds before it reports
            // a failure. Being offline should show right away; TimelineStore
            // tries again when the network returns.
            .retry(enabled: false)
            .execute()
            .value
        // Phase F.1.2.bgpersist — `decode` is async because notes with
        // an `image` background do a per-row Storage fetch. Serial loop
        // (vs `withTaskGroup` + concurrent decode) is fine for typical
        // day loads (5-15 notes, mostly without backgrounds); revisit if
        // we hit a use case with many image-bg notes per day.
        var notes: [MockNote] = []
        notes.reserveCapacity(rows.count)
        for row in rows {
            if let note = await decode(row) { notes.append(note) }
        }
        log.info("Fetched \(notes.count) notes for \(startOfDay)..<\(startOfNext) (\(rows.count - notes.count) skipped)")
        return notes
    }

    /// The notes dated between `start` and `end`, oldest first. Background
    /// photos aren't downloaded, as in `fetchAll`.
    func fetchNotes(userId: UUID, from start: Date, to end: Date) async throws -> [MockNote] {
        try await ensureNoteTypesLoaded()
        async let colors = fetchColorBackgrounds()
        let rows: [NoteRow] = try await fetchAllPages { from, to in
            client.from("notes").select()
                .eq("user_id", value: userId)
                .is("deleted_at", value: nil)
                .gte("occurred_at", value: start)
                .lte("occurred_at", value: end)
                .order("occurred_at").order("id")
                .range(from: from, to: to)
        }
        let backgrounds = try await colors
        var notes: [MockNote] = []
        for row in rows {
            if let note = await decode(row, backgrounds: backgrounds) { notes.append(note) }
        }
        return notes
    }

    /// Every note, newest first, for Library. Background photos aren't
    /// downloaded (that's one request per note), so those notes come with
    /// `.background` in `unreadColumns`.
    func fetchAll(userId: UUID) async throws -> [MockNote] {
        try await ensureNoteTypesLoaded()
        async let colors = fetchColorBackgrounds()
        let rows: [NoteRow] = try await fetchAllPages { from, to in
            client
                .from("notes")
                .select()
                .eq("user_id", value: userId)
                .is("deleted_at", value: nil)
                .order("occurred_at", ascending: false)
                .order("id")
                .range(from: from, to: to)
        }
        let backgrounds = try await colors
        var notes: [MockNote] = []
        notes.reserveCapacity(rows.count)
        for row in rows {
            if let note = await decode(row, backgrounds: backgrounds) { notes.append(note) }
        }
        return notes
    }

    struct DeletedNote: Identifiable {
        let note: MockNote
        let deletedAt: Date
        var id: UUID { note.id }
    }

    /// The last notes the user deleted, most recent first.
    func fetchDeleted(userId: UUID, limit: Int = 200) async throws -> [DeletedNote] {
        try await ensureNoteTypesLoaded()
        async let colors = fetchColorBackgrounds()
        let rows: [NoteRow] = try await client
            .from("notes")
            .select()
            .eq("user_id", value: userId)
            .not("deleted_at", operator: .is, value: "null")
            .order("deleted_at", ascending: false)
            .limit(limit)
            .execute()
            .value
        let backgrounds = try await colors
        var notes: [DeletedNote] = []
        for row in rows {
            // Emptied by `deleteForever`, and only there for the importer.
            if row.title == nil, row.body.isEmpty,
               let data = row.structured_data, case .healthImport = data.payload,
               data.details == nil, !data.isUnread { continue }
            guard let deletedAt = row.deleted_at, let note = await decode(row, backgrounds: backgrounds) else { continue }
            notes.append(DeletedNote(note: note, deletedAt: deletedAt))
        }
        return notes
    }

    /// One note with everything, including its background photo.
    func fetchNote(id: UUID) async throws -> MockNote? {
        try await ensureNoteTypesLoaded()
        let rows: [NoteRow] = try await client
            .from("notes")
            .select()
            .eq("id", value: id)
            .is("deleted_at", value: nil)
            .retry(enabled: false)
            .execute()
            .value
        guard let row = rows.first else { return nil }
        return await decode(row)
    }

    private func fetchColorBackgrounds() async throws -> [UUID: MockNote.Background] {
        let rows: [BackgroundRow] = try await fetchAllPages { from, to in
            client.from("backgrounds").select().eq("kind", value: "color").order("id").range(from: from, to: to)
        }
        return rows.reduce(into: [:]) { $0[$1.id] = $1.swatch_id.map { .color(swatchId: $0) } }
    }

    /// Phase F.1.2.weekstrip — returns the set of local-calendar days
    /// within the week containing `day` that have at least one
    /// non-deleted note for `userId`. Powers the Today screen's week
    /// strip indicator: each filled day shows a sage dot, empty days
    /// an outline.
    ///
    /// Selects only `occurred_at` (not the full row body) so the query
    /// stays small. Notes with NULL `occurred_at` (evergreen — Phase
    /// F+) don't belong on a dated week strip and are filtered server-
    /// side via `gte`/`lt` on the column.
    func fetchDaysWithNotes(userId: UUID, weekContaining day: Date) async throws -> Set<Date> {
        let cal = Calendar.current
        guard let interval = cal.dateInterval(of: .weekOfYear, for: day) else { return [] }
        let rows: [OccurredAtRow] = try await client
            .from("notes")
            .select("occurred_at")
            .eq("user_id", value: userId)
            .is("deleted_at", value: nil)
            .gte("occurred_at", value: interval.start)
            .lt("occurred_at", value: interval.end)
            .retry(enabled: false)  // the app retries when it is back online
            .execute()
            .value
        return Set(rows.compactMap { row in
            row.occurred_at.flatMap { cal.startOfDay(for: $0) }
        })
    }

    /// Calendar tab — per-day note-type presence for the local-calendar
    /// month containing `month`. One narrow query (`occurred_at, type_id`)
    /// per month; the rows collapse into a per-day set of types for the
    /// grid's pigment dots.
    func fetchMonthTypeSummary(userId: UUID, month: Date) async throws -> [Date: Set<NoteType>] {
        try await ensureNoteTypesLoaded()
        struct SummaryRow: Decodable {
            let occurred_at: Date?
            let type_id: UUID
        }
        let cal = Calendar.current
        let start = MonthGridModel.monthStart(containing: month, calendar: cal)
        guard let end = cal.date(byAdding: .month, value: 1, to: start) else { return [:] }
        let rows: [SummaryRow] = try await client
            .from("notes")
            .select("occurred_at, type_id")
            .eq("user_id", value: userId)
            .is("deleted_at", value: nil)
            .gte("occurred_at", value: start)
            .lt("occurred_at", value: end)
            .execute()
            .value
        var result: [Date: Set<NoteType>] = [:]
        for row in rows {
            guard let occurredAt = row.occurred_at else { continue }
            result[cal.startOfDay(for: occurredAt), default: []].insert(type(for: row.type_id))
        }
        log.info("Month summary \(start): \(result.count) active days from \(rows.count) notes")
        return result
    }

    /// Health auto-import dedupe — every HK session uuid ever imported
    /// for this user, INCLUDING soft-deleted rows: a removed import is
    /// a tombstone ("the user said no"), not an invitation to re-import.
    func fetchImportedHealthUUIDs(userId: UUID) async throws -> Set<String> {
        struct Row: Decodable { let hk_uuid: String? }
        // Matched on the uuid rather than on `kind`, because an import the
        // user added exercises to is stored as a workout.
        let rows: [Row] = try await fetchAllPages { from, to in
            client
                .from("notes")
                .select("hk_uuid:structured_data->>hk_uuid")
                .eq("user_id", value: userId)
                .not("structured_data->>hk_uuid", operator: .is, value: "null")
                .order("created_at")
                .order("id")
                .range(from: from, to: to)
        }
        return Set(rows.compactMap(\.hk_uuid))
    }

    /// Progress: when each note was and its type, nothing more.
    func fetchMarks(userId: UUID, since: Date) async throws -> [ProgressStore.Mark] {
        try await ensureNoteTypesLoaded()
        struct Row: Decodable {
            let occurred_at: Date?
            let type_id: UUID
        }
        let rows: [Row] = try await fetchAllPages { from, to in
            client.from("notes").select("occurred_at, type_id")
                .eq("user_id", value: userId)
                .is("deleted_at", value: nil)
                .is("cancelled_at", value: nil)
                .gte("occurred_at", value: since)
                .order("occurred_at", ascending: false).order("id")
                .range(from: from, to: to)
        }
        return rows.compactMap { row in
            row.occurred_at.map { .init(at: $0, type: type(for: row.type_id)) }
        }
    }

    /// Progress: the details of some kinds of note, without their words and
    /// photos.
    func fetchLookBack(userId: UUID, types: [NoteType], since: Date, before: Date = .distantFuture) async throws -> [LookBackNote] {
        try await ensureNoteTypesLoaded()
        struct Row: Decodable {
            let occurred_at: Date?
            let type_id: UUID
            let title: String?
            let details: NoteDetails?
            let stat: String?

            enum CodingKeys: CodingKey { case occurred_at, type_id, title, details, stat }

            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: CodingKeys.self)
                occurred_at = try box.decodeIfPresent(Date.self, forKey: .occurred_at)
                type_id = try box.decode(UUID.self, forKey: .type_id)
                title = try box.decodeIfPresent(String.self, forKey: .title)
                // One note from a newer version doesn't cost the rest.
                details = try? box.decode(NoteDetails.self, forKey: .details)
                stat = try? box.decode(String.self, forKey: .stat)
            }
        }
        let ids = try types.map(typeId(for:))
        let rows: [Row] = try await fetchAllPages { from, to in
            client.from("notes").select("occurred_at, type_id, title, details:structured_data->details, stat:structured_data->>value")
                .eq("user_id", value: userId)
                .in("type_id", values: ids)
                .is("deleted_at", value: nil)
                .is("cancelled_at", value: nil)
                .gte("occurred_at", value: since)
                .lt("occurred_at", value: before)
                .order("occurred_at", ascending: false).order("id")
                .range(from: from, to: to)
        }
        return rows.compactMap { row in
            guard let at = row.occurred_at else { return nil }
            return LookBackNote(occurredAt: at, type: type(for: row.type_id), title: row.title ?? "", details: row.details, stat: row.stat)
        }
    }

    /// Progress: how far runs and walks were, and what was lifted.
    func fetchMoves(userId: UUID, since: Date, before: Date = .distantFuture) async throws -> [LookBackNote] {
        try await ensureNoteTypesLoaded()
        struct Row: Decodable {
            let id: UUID
            let occurred_at: Date?
            let type_id: UUID
            let title: String?
            /// Only read for its first words, which stand in for a title.
            let body: [BodyBlockDTO]
            let structured_data: StructuredDataDTO?

            enum CodingKeys: CodingKey { case id, occurred_at, type_id, title, body, structured_data }

            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: CodingKeys.self)
                id = try box.decode(UUID.self, forKey: .id)
                occurred_at = try box.decodeIfPresent(Date.self, forKey: .occurred_at)
                type_id = try box.decode(UUID.self, forKey: .type_id)
                title = try box.decodeIfPresent(String.self, forKey: .title)
                body = (try? box.decodeIfPresent([BodyBlockDTO].self, forKey: .body)) ?? []
                // One note from a newer version doesn't cost the rest.
                structured_data = try? box.decode(StructuredDataDTO.self, forKey: .structured_data)
            }
        }
        let ids = try [NoteType.workout, .activity].map(typeId(for:))
        let rows: [Row] = try await fetchAllPages { from, to in
            client.from("notes").select("id, occurred_at, type_id, title, body, structured_data")
                .eq("user_id", value: userId)
                .in("type_id", values: ids)
                .is("deleted_at", value: nil)
                .is("cancelled_at", value: nil)
                .gte("occurred_at", value: since)
                .lt("occurred_at", value: before)
                .order("occurred_at", ascending: false).order("id")
                .range(from: from, to: to)
        }
        return rows.compactMap { row in
            guard let at = row.occurred_at else { return nil }
            let body = row.body.compactMap { block -> TextBlock? in
                if case .paragraph(let text) = block { return .paragraph(text) }
                return nil
            }
            var note = MockNote(id: row.id, occurredAt: at, type: type(for: row.type_id), content: .text(title: row.title ?? "", body: body))
            if case .workout(let entries, _, let activity, _, let uuid)? = row.structured_data?.payload {
                (note.workoutEntries, note.workoutActivity, note.healthImportUUID) = (entries, activity, uuid)
            }
            note.details = row.structured_data?.details
            return LookBackNote(move: note)
        }
    }

    /// The first photo of each of these notes that has one.
    func fetchPhotos(userId: UUID, noteIds: [UUID]) async throws -> [UUID: GoalSummary.Photo] {
        guard !noteIds.isEmpty else { return [:] }
        struct Row: Decodable {
            let id: UUID
            let title: String?
            let body: [BodyBlockDTO]
        }
        let rows: [Row] = try await client.from("notes").select("id, title, body")
            .eq("user_id", value: userId)
            .in("id", values: noteIds)
            .is("deleted_at", value: nil)
            .execute().value
        return Dictionary(rows.compactMap { row in
            row.body.lazy.compactMap { block in if case .media(let media) = block { media.toPayload() } else { nil } }.first.map { (row.id, .init(id: row.id, title: row.title ?? "", media: $0)) }
        }, uniquingKeysWith: { $1 })
    }

    /// Every row of a query, a page at a time. Supabase caps a single
    /// response at 1,000 rows and says nothing when it cuts one short.
    /// `query` must have a stable order.
    private func fetchAllPages<Row: Decodable>(
        pageSize: Int = 1000,
        _ query: (_ from: Int, _ to: Int) -> PostgrestTransformBuilder
    ) async throws -> [Row] {
        var all: [Row] = []
        while true {
            let page: [Row] = try await query(all.count, all.count + pageSize - 1).execute().value
            all += page
            if page.count < pageSize { return all }
        }
    }

    // MARK: - Writes

    /// Uploads whatever `note` carries that isn't in Storage yet (photos,
    /// videos, a new background image) and returns the note pointing at the
    /// uploads. Kept apart from the row write so a retry after a dropped
    /// connection doesn't send a video a second time.
    func uploadAttachments(of note: MockNote, userId: UUID) async throws -> MockNote {
        var prepared = note
        switch note.content {
        case .media(let payload):
            prepared.content = .media(try await uploadIfNeeded(payload, userId: userId))
        case .text(let title, var blocks):
            for i in blocks.indices {
                guard case .media(let payload, let size) = blocks[i].kind else { continue }
                blocks[i].kind = .media(try await uploadIfNeeded(payload, userId: userId), size: size)
            }
            prepared.content = .text(title: title, body: blocks)
        case .stat, .list, .quote:
            break
        }
        if case .image(let image) = note.background, image.savedRowId == nil {
            let rowId = try await saveBackgroundImage(image, userId: userId)
            prepared.background = .image(MockNote.ImageBackground(
                imageData: image.imageData, opacity: image.opacity, cacheKey: rowId.uuidString
            ))
        }
        return prepared
    }

    /// Creates the note's row. If it's already there (an earlier attempt got
    /// through but its reply didn't), brings it up to date instead, or leaves
    /// it alone when `onlyIfMissing` is set.
    func insert(_ note: MockNote, userId: UUID, onlyIfMissing: Bool = false) async throws {
        let payload = try await encode(note, userId: userId)
        var newRow = payload
        // A fresh row has no unread data to overwrite.
        newRow.unreadColumns.remove(.structuredData)
        do {
            try await client.from("notes").insert(newRow).execute()
            log.info("Inserted note: id=\(note.id) type=\(note.type.rawValue)")
        } catch let error as PostgrestError where error.code == Self.duplicateKeyCode {
            log.info("Note \(note.id) already exists (onlyIfMissing=\(onlyIfMissing))")
            guard !onlyIfMissing else { return }
            try await client.from("notes").update(payload).eq("id", value: note.id).execute()
        }
    }

    /// Writes an existing note's content. Returns `false` when no such row
    /// exists: a filter that matches nothing isn't an error to PostgREST, so
    /// without checking, an edit to a missing note would look saved.
    func update(_ note: MockNote, userId: UUID) async throws -> Bool {
        struct IdRow: Decodable { let id: UUID }
        let payload = try await encode(note, userId: userId)
        let rows: [IdRow] = try await client
            .from("notes")
            .update(payload)
            .eq("id", value: note.id)
            .select("id")
            .execute()
            .value
        log.info("Updated note: id=\(note.id) type=\(note.type.rawValue) rows=\(rows.count)")
        return !rows.isEmpty
    }

    /// Writes only the columns in `change`: done, cancelled, pinned, deleted
    /// and the card's position. Kept out of `update` so saving an edit never
    /// disturbs them.
    func updateStatus(noteId: UUID, _ change: NoteStatusChange) async throws {
        // `nil` goes out as an explicit null, which is what empties a column.
        // A struct with optional properties would leave those keys out and
        // change nothing.
        var patch: [String: NoteStatusColumn] = [:]
        if let value = change.completedAt { patch["completed_at"] = .date(value.date) }
        if let value = change.cancelledAt { patch["cancelled_at"] = .date(value.date) }
        if let value = change.pinnedAt { patch["pinned_at"] = .date(value.date) }
        if let value = change.deletedAt { patch["deleted_at"] = .date(value.date) }
        if let position = change.position { patch["position"] = .number(position.value) }
        guard !patch.isEmpty else { return }
        try await client.from("notes").update(patch).eq("id", value: noteId).execute()
        log.info("Updated status: id=\(noteId) fields=\(patch.keys.sorted().joined(separator: ","))")
    }

    // MARK: - Deleting for good

    /// The server's clock, from the header every reply carries.
    func serverDate() async throws -> Date {
        let reply = try await client.from("note_types").select("id").limit(1).execute()
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.timeZone = .gmt
        format.dateFormat = "EEE, dd MMM yyyy HH:mm:ss zzz"
        guard let date = reply.response.value(forHTTPHeaderField: "Date").flatMap(format.date) else {
            throw URLError(.cannotParseResponse)
        }
        return date
    }

    func fetchDeletedIds(userId: UUID, before: Date) async throws -> [UUID] {
        struct IdRow: Decodable { let id: UUID }
        let rows: [IdRow] = try await fetchAllPages { from, to in
            client.from("notes").select("id")
                .eq("user_id", value: userId)
                .lt("deleted_at", value: before)
                .order("id")
                .range(from: from, to: to)
        }
        return rows.map(\.id)
    }

    /// Removes notes that are in Recently Deleted, and the files only they
    /// used. Repeats of a reminder point to the same photos, so a file stays
    /// for as long as any other note, deleted or not, still has it.
    ///
    /// The rows go first. If a file can't be removed after that it's only
    /// left over; the other way around, a note could lose its photo.
    func deleteForever(_ ids: [UUID], userId: UUID, keepingFilesOf unsent: [MockNote] = []) async throws {
        struct Row: Decodable {
            let id: UUID
            let body: AnyJSON
            let background_id: UUID?
        }
        struct IdRow: Decodable { let id: UUID }
        struct Import: Decodable { let id: UUID; let hk_uuid: String }
        guard !ids.isEmpty else { return }
        let all: [Row] = try await fetchAllPages { from, to in
            client.from("notes").select("id, body, background_id")
                .eq("user_id", value: userId).order("id").range(from: from, to: to)
        }

        // A deleted Health workout keeps its session id, or the importer,
        // which looks back a week, would add it again. Until it's older than
        // that only its content goes.
        let recentImports: [Import] = try await client.from("notes")
            .select("id, hk_uuid:structured_data->>hk_uuid")
            .eq("user_id", value: userId)
            .not("deleted_at", operator: .is, value: "null")
            .not("structured_data->>hk_uuid", operator: .is, value: "null")
            .gte("occurred_at", value: Date.now - 14 * 86_400)
            .execute().value
        let kept = recentImports.filter { ids.contains($0.id) }
        let keptIds = Set(kept.map(\.id))

        var removed = Set<UUID>()
        // Kept for the end: files of the notes that did go are removed first,
        // because nothing points to them any more.
        var failure: (any Error)?
        do {
            for item in kept {
                let erased: [String: AnyJSON] = [
                    "title": .null, "body": .array([]), "background_id": .null, "tags": .array([]),
                    "structured_data": .object(["kind": "health_import", "hk_uuid": .string(item.hk_uuid)]),
                ]
                let rows: [IdRow] = try await client.from("notes").update(erased)
                    .eq("id", value: item.id).not("deleted_at", operator: .is, value: "null")
                    .select("id").execute().value
                removed.formUnion(rows.map(\.id))
            }
            let rest = ids.filter { !keptIds.contains($0) }
            for start in stride(from: 0, to: rest.count, by: 50) {
                // Only what is still deleted: it may have been restored elsewhere.
                let rows: [IdRow] = try await client.from("notes").delete()
                    .in("id", values: Array(rest[start..<min(start + 50, rest.count)]))
                    .not("deleted_at", operator: .is, value: "null")
                    .select("id").execute().value
                removed.formUnion(rows.map(\.id))
            }
        } catch {
            failure = error
        }
        log.info("Deleted \(removed.count) note(s) for good")

        var files = Set<String>(), filesInUse = Set<String>()
        var backgrounds = Set<UUID>(), backgroundsInUse = Set<UUID>()
        for row in all {
            let isRemoved = removed.contains(row.id)
            if isRemoved { files.formUnion(Self.paths(in: row.body)) } else { filesInUse.formUnion(Self.paths(in: row.body)) }
            if let id = row.background_id {
                if isRemoved { backgrounds.insert(id) } else { backgroundsInUse.insert(id) }
            }
        }
        for note in unsent {
            filesInUse.formUnion(note.mediaPaths)
            if case .image(let image) = note.background, let id = image.savedRowId { backgroundsInUse.insert(id) }
        }
        await removeFiles(files.subtracting(filesInUse), backgrounds: backgrounds.subtracting(backgroundsInUse))
        if let failure { throw failure }
    }

    private func removeFiles(_ paths: Set<String>, backgrounds: Set<UUID>) async {
        func attempt(_ what: String, _ work: () async throws -> Void) async {
            do { try await work() } catch { log.error("Left over \(what): \(error.localizedDescription)") }
        }
        for path in paths {
            await attempt("file") { try await mediaStorage.delete(MediaRef(provider: mediaStorage.providerId, path: path)) }
        }
        for id in backgrounds {
            await attempt("background") {
                // Colors are shared by every note that uses them.
                let rows: [BackgroundRow] = try await client.from("backgrounds").delete()
                    .eq("id", value: id).eq("kind", value: "image").select().execute().value
                guard let path = rows.first?.image_url else { return }
                try await backgroundStorage.delete(MediaRef(provider: backgroundStorage.providerId, path: path))
            }
        }
    }

    /// Every `path` in a note's body, whatever kind of block it's in, so a
    /// block from a newer version of the app counts too.
    private static func paths(in json: AnyJSON) -> Set<String> {
        switch json {
        case .array(let items): return items.reduce(into: []) { $0.formUnion(paths(in: $1)) }
        case .object(let fields):
            return fields.reduce(into: []) { found, field in
                if field.key == "path", case .string(let path) = field.value { found.insert(path) }
                found.formUnion(paths(in: field.value))
            }
        default: return []
        }
    }

    /// Postgres `unique_violation`.
    private static let duplicateKeyCode = "23505"

    // MARK: - Reminders

    /// Reminder candidates for `LocalReminderScheduler.refreshAll()` —
    /// upcoming, non-deleted/completed/cancelled notes for `userId`. The
    /// partial index `notes_notification_due_idx` (added in the reminders
    /// migration) covers this query when its WHERE-clause matches.
    ///
    /// Notes without offsets are filtered out by the server, before `limit`
    /// applies. Otherwise a run of plain future notes could fill the page and
    /// push real reminders off the end of it.
    func fetchUpcomingReminders(userId: UUID, limit: Int = 64) async throws -> [ReminderCandidate] {
        struct ReminderRow: Decodable {
            let id: UUID
            let title: String?
            let body: Lenient<[BodyBlockDTO]>?
            let occurred_at: Date
            let notification_offsets: [Int]?
        }
        let rows: [ReminderRow] = try await client
            .from("notes")
            .select("id, title, body, occurred_at, notification_offsets")
            .eq("user_id", value: userId)
            .gt("occurred_at", value: Date.now)
            .is("deleted_at", value: nil)
            .is("completed_at", value: nil)
            .is("cancelled_at", value: nil)
            .not("notification_offsets", operator: .is, value: "null")
            .order("occurred_at", ascending: true)
            .limit(limit)
            .execute()
            .value
        return rows.compactMap { row in
            guard let offsets = row.notification_offsets, !offsets.isEmpty else { return nil }
            let body = (row.body?.value ?? []).compactMap { block -> TextBlock? in
                if case .paragraph(let text) = block { return .paragraph(text) }
                return nil
            }
            let words = ReminderCandidate.words(title: row.title ?? "", body: body)
            return ReminderCandidate(
                noteId: row.id,
                title: words.title,
                message: words.message,
                occurredAt: row.occurred_at,
                notificationOffsets: offsets
            )
        }
    }

    // MARK: - note_types cache

    private func ensureNoteTypesLoaded() async throws {
        if typesLoaded { return }
        let rows: [NoteTypeRow] = try await client
            .from("note_types")
            .select("id, slug")
            .is("created_by_user_id", value: nil)
            .retry(enabled: false)
            .execute()
            .value
        for row in rows {
            noteTypeIdBySlug[row.slug] = row.id
            noteTypeSlugById[row.id] = row.slug
        }
        typesLoaded = true
        log.info("Loaded \(rows.count) system note_types")
    }

    private func typeId(for type: NoteType) throws -> UUID {
        if case .custom(let id) = type { return id }
        // A server that hasn't been given Reminder yet keeps it as an
        // Appointment, which is what reminders were before.
        guard let id = noteTypeIdBySlug[type.rawValue] ?? (type == .reminder ? noteTypeIdBySlug[NoteType.appointment.rawValue] : nil) else {
            throw NotesRepositoryError.unknownNoteTypeSlug(type.rawValue)
        }
        return id
    }

    /// The user's own types, and built-in ones from a newer version, come
    /// back by id. Saving the note then keeps the type it had.
    private func type(for id: UUID) -> NoteType {
        noteTypeSlugById[id].flatMap(NoteType.init(rawValue:)) ?? NoteTypeStore.shared.current(.custom(id))
    }

    // MARK: - Encode (client → server)

    private func encode(_ note: MockNote, userId: UUID) async throws -> NoteRowWrite {
        try await ensureNoteTypesLoaded()
        let typeId = try typeId(for: note.type)
        let title: String?
        var body: [BodyBlockDTO] = []
        let structuredPayload: StructuredDataDTO.Payload?

        switch note.content {
        case .text(let t, let blocks):
            title = t.isEmpty ? nil : t
            for block in blocks {
                if let dto = try await encodeBlock(block, userId: userId) {
                    body.append(dto)
                }
            }
            // The workout log rides structured_data alongside the text
            // body. A Health import keeps its session uuid even after the
            // user logs exercises on it; losing it would import the same
            // session again.
            if note.hasWorkoutDetails {
                structuredPayload = .workout(
                    entries: note.workoutEntries,
                    durationSeconds: note.workoutDurationSeconds,
                    activity: note.workoutActivity,
                    effort: note.workoutEffort,
                    healthUUID: note.healthImportUUID
                )
            } else if let hkUUID = note.healthImportUUID {
                structuredPayload = .healthImport(uuid: hkUUID)
            } else {
                structuredPayload = note.details == nil ? nil : .details
            }
        case .stat(let t, let value, let sub):
            title = t.isEmpty ? nil : t
            structuredPayload = .stat(value: value, sub: sub)
        case .list(let t, let items):
            title = t.isEmpty ? nil : t
            structuredPayload = .list(items: items)
        case .quote(let text):
            title = nil
            structuredPayload = .quote(text: text)
        case .media(let payload):
            // Standalone media has one body block and uses its caption as the title.
            title = nil
            structuredPayload = note.details == nil ? nil : .details
            let dto = try await encodeMediaBlock(payload, userId: userId, size: nil)
            body = [dto]
        }

        let structuredData = structuredPayload.map { StructuredDataDTO(payload: $0, details: note.details) }

        // Phase F.1.2.bgpersist — encode the note's background. Image
        // backgrounds upload bytes to the `note-backgrounds` Storage
        // bucket and INSERT a `backgrounds` row whose id we link via
        // `notes.background_id`. Color (swatch) backgrounds are not yet
        // persisted — separate Phase F+ TODO for the swatch ↔ background
        // resolver. Failures bubble up; the note insert won't fly with
        // a half-written background.
        let backgroundId = try await encodeBackground(note.background, userId: userId)

        return NoteRowWrite(
            id: note.id,
            user_id: userId,
            type_id: typeId,
            title: title,
            body: body,
            structured_data: structuredData,
            occurred_at: note.occurredAt,
            title_style: note.titleStyle.flatMap(TitleStyleDTO.init(from:)),
            background_id: backgroundId,
            // Empty array → null so the partial reminder index drops the
            // row (a non-reminder note shouldn't be in the firing query).
            notification_offsets: note.notificationOffsets.isEmpty ? nil : note.notificationOffsets,
            repeat_rule: note.repeatRule,
            tags: note.tags,
            recurred_from_id: note.recurredFromId,
            unreadColumns: note.unreadColumns
        )
    }

    /// The `backgrounds` row id to link from the note, or `nil` for none.
    /// Image backgrounds were given a row by `uploadAttachments`.
    private func encodeBackground(_ background: MockNote.Background?, userId: UUID) async throws -> UUID? {
        guard let background else { return nil }
        switch background {
        case .color(let swatchId):
            // Phase F.1.2.swatchpersist — find-or-INSERT a per-user
            // `backgrounds` row for this swatch. SELECT first (most users
            // re-pick the same handful of swatches, so the cache hit rate
            // is high in practice); if missing, INSERT a new row keyed
            // by the design-system swatch id. Future enhancement: an
            // in-memory `swatchId → backgrounds.id` cache to skip the
            // SELECT after the first hit per session. Phase 1 lookups
            // are 1 row each, RLS-scoped to the user — cheap enough.
            if let existing = try await fetchBackgroundIdForSwatch(swatchId, userId: userId) {
                return existing
            }
            let row = BackgroundRowInsert(
                user_id: userId,
                label: nil,
                kind: "color",
                swatch_id: swatchId,
                color_hex: nil,
                image_url: nil,
                opacity: 1.0
            )
            let inserted: BackgroundRow = try await client
                .from("backgrounds")
                .insert(row, returning: .representation)
                .select()
                .single()
                .execute()
                .value
            log.info("Inserted swatch backgrounds row id=\(inserted.id) swatch=\(swatchId)")
            return inserted.id
        case .image(let img):
            if let saved = img.savedRowId { return saved }
            return try await saveBackgroundImage(img, userId: userId)
        }
    }

    /// Uploads a background photo to the `note-backgrounds` bucket and records
    /// it in `backgrounds`. Returns the new row's id.
    private func saveBackgroundImage(_ img: MockNote.ImageBackground, userId: UUID) async throws -> UUID {
        let ref = try await backgroundStorage.upload(
            img.imageData,
            contentType: "image/jpeg",
            userId: userId,
            filename: "\(UUID().uuidString.lowercased()).jpg"
        )
        let row = BackgroundRowInsert(
            user_id: userId,
            label: nil,
            kind: "image",
            swatch_id: nil,
            color_hex: nil,
            image_url: ref.path,
            opacity: img.opacity
        )
        let inserted: BackgroundRow = try await client
            .from("backgrounds")
            .insert(row, returning: .representation)
            .select()
            .single()
            .execute()
            .value
        log.info("Inserted backgrounds row id=\(inserted.id) image_url=\(ref.path)")
        return inserted.id
    }

    /// Phase F.1.2.bgpersist + F.1.2.swatchpersist — fetches a
    /// `backgrounds` row by id and resolves it back to a
    /// `MockNote.Background`. Image rows reconstruct a `MediaRef` from
    /// the stored bucket path, sign a short-lived URL, and download
    /// bytes. Color (swatch) rows resolve to `.color(swatchId)` directly
    /// from the row's `swatch_id` column — the iOS palette repository
    /// renders the actual color from the design-system swatch JSON, so
    /// the row only needs to remember the swatch id.
    ///
    /// Errors are caught and logged rather than thrown — a missing /
    /// network-failed background shouldn't take down the whole note.
    /// The note loads without its background, and `decode` marks the column
    /// unread so saving the note doesn't remove it.
    private func fetchBackground(id: UUID) async -> MockNote.Background? {
        do {
            let row: BackgroundRow = try await client
                .from("backgrounds")
                .select()
                .eq("id", value: id)
                .single()
                .execute()
                .value
            switch row.kind {
            case "image":
                guard let path = row.image_url else { return nil }
                let ref = MediaRef(provider: SupabaseStorageImpl.id, path: path)
                let storage = backgroundStorage
                let signed = try await storage.signedURL(for: ref, ttlSeconds: 3000)
                let (data, _) = try await URLSession.shared.data(from: signed)
                // Phase F.1.2.bgcache — pass the row id as the
                // `BackgroundImageCache` key so card re-renders skip
                // the re-decode (sub-perceptible per render but stacks
                // visibly under refetch-induced cascades).
                return .image(MockNote.ImageBackground(
                    imageData: data,
                    opacity: row.opacity,
                    cacheKey: row.id.uuidString
                ))
            case "color":
                guard let swatchId = row.swatch_id else { return nil }
                return .color(swatchId: swatchId)
            default:
                return nil
            }
        } catch {
            log.warning("fetchBackground(id: \(id)) failed: \(error.localizedDescription) — note loads without background")
            return nil
        }
    }

    /// Phase F.1.2.swatchpersist — looks up an existing `backgrounds`
    /// row for the given swatch id, scoped to the user (RLS will only
    /// return their own rows). Returns nil if no row exists yet — the
    /// caller then INSERTs a fresh one. Picks the oldest matching row
    /// if duplicates exist (shouldn't happen but defensive — race with
    /// concurrent inserts could in theory create dupes; we just stick
    /// with whichever wins, no harm).
    private func fetchBackgroundIdForSwatch(_ swatchId: String, userId: UUID) async throws -> UUID? {
        struct IdRow: Decodable { let id: UUID }
        let rows: [IdRow] = try await client
            .from("backgrounds")
            .select("id")
            .eq("user_id", value: userId)
            .eq("kind", value: "color")
            .eq("swatch_id", value: swatchId)
            .order("created_at", ascending: true)
            .limit(1)
            .execute()
            .value
        return rows.first?.id
    }

    private func encodeBlock(_ block: TextBlock, userId: UUID) async throws -> BodyBlockDTO? {
        switch block.kind {
        case .paragraph(let text):
            return .paragraph(text)
        case .media(let payload, let size):
            return try await encodeMediaBlock(payload, userId: userId, size: size, placement: block.placement)
        case .unsupported(let json):
            return .unsupported(try JSONDecoder().decode(AnyJSON.self, from: json))
        }
    }

    /// The block that references already-uploaded media. Uploads first if
    /// something hasn't been yet.
    private func encodeMediaBlock(
        _ payload: MediaPayload,
        userId: UUID,
        size: MediaBlockSize?,
        placement: MediaPlacement? = nil
    ) async throws -> BodyBlockDTO {
        let uploaded = try await uploadIfNeeded(payload, userId: userId)
        return .media(MediaBlockDTO(
            mediaKind: uploaded.kind,
            aspect: Double(uploaded.aspectRatio),
            caption: uploaded.caption,
            capturedAt: uploaded.capturedAt,
            size: size?.rawValue,
            ref: uploaded.ref,
            posterRef: uploaded.posterRef,
            thumbnailRef: uploaded.thumbnailRef,
            placement: placement
        ))
    }

    /// Sends the full asset plus its small companion (a video's poster, an
    /// image's thumbnail) to Storage, skipping whatever already has a ref.
    /// Images are HEIC and videos MP4 (HEVC); `MediaImporter` sees to that.
    private func uploadIfNeeded(_ payload: MediaPayload, userId: UUID) async throws -> MediaPayload {
        let storage = mediaStorage
        let isVideo = payload.kind == .video

        func upload(_ data: Data?, suffix: String = "") async throws -> MediaRef? {
            guard let data else { return nil }
            // Photos are HEIC unless encoding failed, which leaves a JPEG.
            // Name them by what they are, not by what was intended.
            let isJPEG = data.starts(with: [0xFF, 0xD8, 0xFF])
            let isVideoFile = isVideo && suffix.isEmpty
            let (ext, contentType) = isVideoFile ? ("mp4", "video/mp4")
                : isJPEG || isVideo ? ("jpg", "image/jpeg") : ("heic", "image/heic")
            return try await storage.upload(
                data,
                contentType: contentType,
                userId: userId,
                filename: "\(UUID().uuidString.lowercased())\(suffix).\(ext)"
            )
        }

        var ref = payload.ref
        if ref == nil {
            ref = try await upload(payload.data)
        }
        guard let ref else { throw NotesRepositoryError.mediaMissing }

        var posterRef = payload.posterRef
        if posterRef == nil, isVideo {
            posterRef = try await upload(payload.posterData, suffix: "-poster")
        }
        var thumbnailRef = payload.thumbnailRef
        if thumbnailRef == nil, !isVideo {
            thumbnailRef = try await upload(payload.thumbnailData, suffix: "-thumb")
        }

        return MediaPayload(
            kind: payload.kind,
            data: payload.data,
            posterData: payload.posterData,
            thumbnailData: payload.thumbnailData,
            aspectRatio: payload.aspectRatio,
            caption: payload.caption,
            capturedAt: payload.capturedAt,
            ref: ref,
            posterRef: posterRef,
            thumbnailRef: thumbnailRef
        )
    }

    // MARK: - Decode (server → client)

    /// Phase F.1.2.bgpersist — became `async` so background fetches can
    /// happen inline with the rest of the row decode. Backgrounds need a
    /// separate `backgrounds` table SELECT + a Storage signed-URL fetch
    /// for image bytes; doing this here keeps the `MockNote` returned to
    /// callers fully populated. The bg fetch is wrapped in a graceful
    /// catch (logs + returns nil), so a failed background still returns
    /// the note with no background — never blocks loading the rest.
    /// - Parameter backgrounds: Already fetched ones to choose from. Without
    ///   it the note's own background is fetched, photo included.
    private func decode(_ row: NoteRow, backgrounds: [UUID: MockNote.Background]? = nil) async -> MockNote? {
        let type = type(for: row.type_id)

        // Workout entries ride structured_data but the note's *content*
        // is still text-shaped (title + body blocks) — pull them out
        // first, then let the content decode fall through to the text
        // path below.
        var workoutEntries: [WorkoutEntry] = []
        var workoutDuration: Int? = nil
        var workoutActivity: String? = nil
        var workoutEffort: WorkoutEffort? = nil
        var healthImportUUID: String? = nil
        if case .workout(let entries, let durationSeconds, let activity, let effort, let hkUUID)? = row.structured_data?.payload {
            workoutEntries = entries
            workoutDuration = durationSeconds
            workoutActivity = activity
            workoutEffort = effort
            healthImportUUID = hkUUID
        }
        if case .healthImport(let uuid)? = row.structured_data?.payload {
            healthImportUUID = uuid
        }

        let content: MockNote.Content
        if let sd = row.structured_data?.payload, sd.isContentVariant {
            switch sd {
            case .stat(let value, let sub):
                content = .stat(title: row.title ?? "", value: value, sub: sub)
            case .list(let items):
                content = .list(title: row.title ?? "", items: items)
            case .quote(let text):
                content = .quote(text: text)
            case .workout, .healthImport, .details, .unknown:
                // Not content variants — handled above / ignored. The
                // guard on `isContentVariant` means we never land here;
                // the cases exist to keep the switch exhaustive.
                content = .text(title: row.title ?? "", body: [])
            }
        } else if type == .media,
                  case let .media(media)? = row.body.first,
                  row.body.count == 1 {
            // Standalone media has exactly one body block and the media type.
            content = .media(media.toPayload())
        } else {
            // Default: text variant, body blocks → paragraph + inline
            // media TextBlocks. Inline media is reconstructed with refs
            // populated and inline bytes nil (lazy fetch via MediaResolver).
            // Block ids are derived from the row, not random, so the same
            // note fetched twice compares equal and doesn't redraw.
            let blocks: [TextBlock] = row.body.enumerated().map { index, dto in
                let id = MockNote.itemId(noteId: row.id, index: index)
                switch dto {
                case .paragraph(let text):
                    return TextBlock(id: id, kind: .paragraph(text))
                case .media(let m):
                    let size = m.size.flatMap(MediaBlockSize.init(rawValue:)) ?? .medium
                    return TextBlock(id: id, kind: .media(m.toPayload(), size: size), placement: m.placement)
                case .unsupported(let json):
                    return TextBlock(id: id, kind: .unsupported((try? JSONEncoder().encode(json)) ?? Data()))
                }
            }
            content = .text(title: row.title ?? "", body: blocks)
        }

        let background: MockNote.Background? = await {
            guard let bgId = row.background_id else { return nil }
            if let backgrounds { return backgrounds[bgId] }
            return await fetchBackground(id: bgId)
        }()

        var unread: Set<MockNote.UnreadColumn> = []
        if row.background_id != nil, background == nil { unread.insert(.background) }
        if row.structured_data?.isUnread == true { unread.insert(.structuredData) }
        if let rule = row.repeat_rule, rule.value == nil { unread.insert(.repeatRule) }

        var note = MockNote(
            id: row.id,
            occurredAt: row.occurred_at,
            type: type,
            content: content,
            background: background,
            titleStyle: row.title_style?.toTextStyle(),
            notificationOffsets: row.notification_offsets ?? [],
            repeatRule: row.repeat_rule?.value,
            tags: row.tags ?? [],
            completedAt: row.completed_at,
            cancelledAt: row.cancelled_at,
            recurredFromId: row.recurred_from_id,
            workoutEntries: workoutEntries,
            workoutDurationSeconds: workoutDuration,
            workoutActivity: workoutActivity,
            workoutEffort: workoutEffort,
            healthImportUUID: healthImportUUID,
            details: row.structured_data?.details
        )
        note.pinnedAt = row.pinned_at
        note.position = row.position
        note.unreadColumns = unread
        return note
    }
}

private extension MockNote {
    /// Where its photos and videos are in Storage.
    var mediaPaths: [String] {
        let payloads = [mediaPayload].compactMap(\.self) + textBodyBlocks.compactMap { block in
            if case .media(let payload, _) = block.kind { return payload }
            return nil
        }
        return payloads.flatMap { [$0.ref, $0.posterRef, $0.thumbnailRef] }.compactMap { $0?.path }
    }
}

// MARK: - DTOs

/// Mirror of the `note_types` table for the slug↔id cache.
private struct NoteTypeRow: Decodable {
    let id: UUID
    let slug: String
}

/// Phase F.1.2.weekstrip — narrow projection used by
/// `fetchDaysWithNotes`. Selecting only the timestamp column keeps
/// the query payload tiny (a 7-day week typically returns < 100 rows
/// even for a heavy logger).
private struct OccurredAtRow: Decodable {
    let occurred_at: Date?
}

/// Mirror of the `notes` table for `select()` reads.
private struct NoteRow: Decodable {
    let id: UUID
    let user_id: UUID
    let type_id: UUID
    let title: String?
    let body: [BodyBlockDTO]
    let structured_data: StructuredDataDTO?
    let occurred_at: Date?
    let title_style: TitleStyleDTO?
    let background_id: UUID?
    let pinned_at: Date?
    let completed_at: Date?
    let cancelled_at: Date?
    let deleted_at: Date?
    let notification_offsets: [Int]?
    let repeat_rule: Lenient<RepeatRule>?
    let tags: [String]?
    let recurred_from_id: UUID?
    let position: Double?
    let created_at: Date
    let updated_at: Date
}

/// Decodes to `nil` instead of throwing when the value has a shape this build
/// doesn't know. One such row would otherwise fail the whole day's fetch.
private struct Lenient<Value: Decodable>: Decodable {
    let value: Value?
    init(from decoder: Decoder) throws { value = try? Value(from: decoder) }
}

/// Phase F.1.2.bgpersist — mirror of the `backgrounds` table. Fetched
/// per-note when a note's `background_id` is non-nil. Schema accommodates
/// both color (`swatch_id` / `color_hex`) and image (`image_url`) kinds —
/// this round only writes/reads the `image` variant; swatch resolution is
/// a separate Phase F+ TODO.
private struct BackgroundRow: Decodable {
    let id: UUID
    let user_id: UUID?
    let label: String?
    let kind: String          // "color" or "image"
    let swatch_id: String?
    let color_hex: String?
    let image_url: String?    // Bucket-relative path in note-backgrounds, NOT a literal URL
    let opacity: Double
}

/// Insert payload for creating a new `backgrounds` row. Server assigns
/// `id` / `created_at` / `updated_at`; we set `user_id`, `kind`, the
/// kind-specific payload fields, and `opacity`.
private struct BackgroundRowInsert: Encodable {
    let user_id: UUID
    let label: String?
    let kind: String
    let swatch_id: String?
    let color_hex: String?
    let image_url: String?
    let opacity: Double
}

/// A value for `updateStatus`. `nil` is written as null.
private nonisolated enum NoteStatusColumn: Encodable {
    case date(Date?), number(Double?)

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .date(let date): try container.encode(date)
        case .number(let number): try container.encode(number)
        }
    }
}

/// A note's content columns, for both insert and update. `id` is
/// **client-supplied** (matches `MockNote.id`), so the optimistic UI never
/// has to swap in a server-assigned one.
///
/// Emptied fields are written as explicit nulls. Swift's generated encoder
/// leaves `nil` out of the JSON altogether, and to PostgREST a missing key
/// means "don't change this column", so turning off a reminder or removing a
/// background would never reach the server.
///
/// Not written here: `created_at` / `updated_at` (server-generated),
/// `position` and the status columns (see `updateStatus`).
private struct NoteRowWrite: Encodable {
    let id: UUID
    let user_id: UUID
    let type_id: UUID
    let title: String?
    let body: [BodyBlockDTO]
    let structured_data: StructuredDataDTO?
    let occurred_at: Date?
    let title_style: TitleStyleDTO?
    let background_id: UUID?
    let notification_offsets: [Int]?
    let repeat_rule: RepeatRule?
    /// Always an array: the column is `not null default '{}'`.
    let tags: [String]
    let recurred_from_id: UUID?
    /// Columns this device couldn't read, so mustn't clear on an existing row.
    var unreadColumns: Set<MockNote.UnreadColumn>

    private enum CodingKeys: String, CodingKey {
        case id, user_id, type_id, title, body, structured_data, occurred_at, title_style
        case background_id, notification_offsets, repeat_rule, tags, recurred_from_id
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func encode<T: Encodable>(_ value: T?, _ key: CodingKeys, unless unread: MockNote.UnreadColumn) throws {
            if value == nil, unreadColumns.contains(unread) { return }
            try c.encode(value, forKey: key)
        }
        try c.encode(id, forKey: .id)
        try c.encode(user_id, forKey: .user_id)
        try c.encode(type_id, forKey: .type_id)
        try c.encode(title, forKey: .title)
        try c.encode(body, forKey: .body)
        if !unreadColumns.contains(.structuredData) {
            try c.encode(structured_data, forKey: .structured_data)
        }
        try c.encode(occurred_at, forKey: .occurred_at)
        try c.encode(title_style, forKey: .title_style)
        try encode(background_id, .background_id, unless: .background)
        try c.encode(notification_offsets, forKey: .notification_offsets)
        try encode(repeat_rule, .repeat_rule, unless: .repeatRule)
        try c.encode(tags, forKey: .tags)
        // Only ever set when a repeating reminder spawns its next occurrence.
        try c.encodeIfPresent(recurred_from_id, forKey: .recurred_from_id)
    }
}

/// `body jsonb` shape: array of typed blocks. `kind` discriminator follows
/// the schema vocab (`kind` for JSONB shapes; `type` reserved for note
/// category).
private enum BodyBlockDTO: Codable, Hashable {
    case paragraph(RichText)
    case media(MediaBlockDTO)
    /// From a newer version of the app. Written back as it was.
    case unsupported(AnyJSON)

    private enum CodingKeys: String, CodingKey {
        case kind, text, rich
        // Media block fields (flattened into the same object as `kind`):
        case mediaKind, aspect, caption, capturedAt, size, ref, posterRef, thumbnailRef
        case group, layout, side
    }

    private enum Kind: String, Codable {
        case paragraph, media
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        guard let kind = try? c.decode(Kind.self, forKey: .kind) else {
            self = .unsupported(try AnyJSON(from: decoder))
            return
        }
        switch kind {
        case .paragraph:
            self = .paragraph(RichText(
                try c.decodeIfPresent(String.self, forKey: .text) ?? "",
                styles: try? c.decodeIfPresent(RichText.Styles.self, forKey: .rich)
            ))
        case .media:
            self = .media(MediaBlockDTO(
                mediaKind: (try? c.decode(MediaPayload.Kind.self, forKey: .mediaKind)) ?? .image,
                aspect: try c.decodeIfPresent(Double.self, forKey: .aspect) ?? 1.0,
                caption: try c.decodeIfPresent(String.self, forKey: .caption),
                capturedAt: try c.decodeIfPresent(Date.self, forKey: .capturedAt),
                size: try c.decodeIfPresent(String.self, forKey: .size),
                ref: try c.decodeIfPresent(MediaRef.self, forKey: .ref),
                posterRef: try c.decodeIfPresent(MediaRef.self, forKey: .posterRef),
                thumbnailRef: try c.decodeIfPresent(MediaRef.self, forKey: .thumbnailRef),
                placement: (try? c.decodeIfPresent(MediaPlacement.Layout.self, forKey: .layout)).map { layout in
                    MediaPlacement(
                        group: try? c.decodeIfPresent(UUID.self, forKey: .group), layout: layout,
                        side: try? c.decodeIfPresent(MediaPlacement.Side.self, forKey: .side)
                    )
                }
            ))
        }
    }

    func encode(to encoder: Encoder) throws {
        // Before asking for a container, which would make this an empty object.
        if case .unsupported(let json) = self { return try json.encode(to: encoder) }
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case .paragraph(let text):
            try c.encode(Kind.paragraph, forKey: .kind)
            try c.encode(text.text, forKey: .text)
            try c.encodeIfPresent(text.styles, forKey: .rich)
        case .unsupported:
            break
        case .media(let m):
            try c.encode(Kind.media, forKey: .kind)
            try c.encode(m.mediaKind, forKey: .mediaKind)
            try c.encode(m.aspect, forKey: .aspect)
            try c.encodeIfPresent(m.caption, forKey: .caption)
            try c.encodeIfPresent(m.capturedAt, forKey: .capturedAt)
            try c.encodeIfPresent(m.size, forKey: .size)
            try c.encodeIfPresent(m.ref, forKey: .ref)
            try c.encodeIfPresent(m.posterRef, forKey: .posterRef)
            try c.encodeIfPresent(m.thumbnailRef, forKey: .thumbnailRef)
            try c.encodeIfPresent(m.placement?.group, forKey: .group)
            try c.encodeIfPresent(m.placement?.layout, forKey: .layout)
            try c.encodeIfPresent(m.placement?.side, forKey: .side)
        }
    }
}

/// Flattened media-block fields. Kept separate from the parent enum so
/// it's easy to pass around and keeps the encode/decode site readable.
private struct MediaBlockDTO: Codable, Hashable {
    let mediaKind: MediaPayload.Kind
    let aspect: Double
    let caption: String?
    /// Phase F.1.2.exifdate — wall-clock capture moment surfaced in the
    /// viewer's metadata overlay. nil for assets without EXIF / creation
    /// metadata, and for notes saved before this field landed.
    let capturedAt: Date?
    /// Size hint for inline media blocks (`small` / `medium` / `large`).
    /// nil for standalone media notes — the whole card IS the media.
    let size: String?
    let ref: MediaRef?
    let posterRef: MediaRef?
    /// Phase F.1.1b — small image thumbnail ref. Set for image notes;
    /// nil for video (use `posterRef`). Cards prefer this over `ref`.
    let thumbnailRef: MediaRef?
    let placement: MediaPlacement?

    /// Reconstruct an in-memory `MediaPayload` for a fetched note. Bytes
    /// are nil; refs drive lazy resolution via `MediaResolver`.
    func toPayload() -> MediaPayload {
        MediaPayload(
            kind: mediaKind,
            data: nil,
            posterData: nil,
            thumbnailData: nil,
            aspectRatio: CGFloat(aspect),
            caption: caption,
            capturedAt: capturedAt,
            ref: ref,
            posterRef: posterRef,
            thumbnailRef: thumbnailRef
        )
    }
}

/// The structured payload and optional details share a JSON object.
private struct StructuredDataDTO: Codable, Hashable {
    enum Payload: Hashable {
        case stat(value: String, sub: String?)
        case list(items: [String])
        case quote(text: String)
        case workout(
            entries: [WorkoutEntry], durationSeconds: Int?, activity: String?, effort: WorkoutEffort?, healthUUID: String?
        )
        case healthImport(uuid: String)
        case details
        case unknown

        var isContentVariant: Bool {
            switch self {
            case .stat, .list, .quote: return true
            case .workout, .healthImport, .details, .unknown: return false
            }
        }
    }

    let payload: Payload
    let details: NoteDetails?
    let isUnread: Bool

    init(payload: Payload, details: NoteDetails?) {
        self.payload = payload
        self.details = details
        self.isUnread = false
    }

    private enum CodingKeys: String, CodingKey {
        case kind, value, sub, items, text, entries, activity, effort, details
        case durationSeconds = "duration_s"
        case hkUUID = "hk_uuid"
    }

    private enum Kind: String, Codable {
        case stat, list, quote, workout, details
        case healthImport = "health_import"
    }

    init(from decoder: Decoder) throws {
        guard let c = try? decoder.container(keyedBy: CodingKeys.self),
              let kind = try? c.decode(Kind.self, forKey: .kind) else {
            payload = .unknown
            details = nil
            isUnread = true
            return
        }
        // Keep the recognized payload visible even if a newer detail value can't be read.
        let unreadDetails: Bool
        do {
            details = try c.decodeIfPresent(NoteDetails.self, forKey: .details)
            unreadDetails = false
        } catch {
            details = nil
            unreadDetails = true
        }
        isUnread = unreadDetails || (kind == .details && details == nil)
        switch kind {
        case .details:
            payload = isUnread ? .unknown : .details
        case .stat:
            payload = .stat(
                value: try c.decode(String.self, forKey: .value),
                sub: try c.decodeIfPresent(String.self, forKey: .sub)
            )
        case .list:
            payload = .list(items: try c.decode([String].self, forKey: .items))
        case .quote:
            payload = .quote(text: try c.decode(String.self, forKey: .text))
        case .workout:
            payload = .workout(
                entries: try c.decodeIfPresent([WorkoutEntry].self, forKey: .entries) ?? [],
                durationSeconds: try c.decodeIfPresent(Int.self, forKey: .durationSeconds),
                activity: try c.decodeIfPresent(String.self, forKey: .activity),
                // An effort added by a later version isn't worth losing the note over.
                effort: try? c.decodeIfPresent(WorkoutEffort.self, forKey: .effort),
                healthUUID: try c.decodeIfPresent(String.self, forKey: .hkUUID)
            )
        case .healthImport:
            payload = .healthImport(uuid: try c.decodeIfPresent(String.self, forKey: .hkUUID) ?? "")
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encodeIfPresent(details, forKey: .details)
        switch payload {
        case .details:
            try c.encode(Kind.details, forKey: .kind)
        case .stat(let value, let sub):
            try c.encode(Kind.stat, forKey: .kind)
            try c.encode(value, forKey: .value)
            try c.encodeIfPresent(sub, forKey: .sub)
        case .list(let items):
            try c.encode(Kind.list, forKey: .kind)
            try c.encode(items, forKey: .items)
        case .quote(let text):
            try c.encode(Kind.quote, forKey: .kind)
            try c.encode(text, forKey: .text)
        case .workout(let entries, let durationSeconds, let activity, let effort, let healthUUID):
            try c.encode(Kind.workout, forKey: .kind)
            try c.encode(entries, forKey: .entries)
            try c.encodeIfPresent(durationSeconds, forKey: .durationSeconds)
            try c.encodeIfPresent(activity, forKey: .activity)
            try c.encodeIfPresent(effort, forKey: .effort)
            try c.encodeIfPresent(healthUUID, forKey: .hkUUID)
        case .healthImport(let uuid):
            try c.encode(Kind.healthImport, forKey: .kind)
            try c.encode(uuid, forKey: .hkUUID)
        case .unknown:
            // Never encoded — `.unknown` only exists as a decode
            // fallback, and `encode` never constructs it. Encode
            // an empty object defensively rather than crashing.
            break
        }
    }
}

/// `title_style jsonb` shape mirroring `Models/TextStyle.swift`.
private struct TitleStyleDTO: Codable, Hashable {
    let fontId: String?
    let colorId: String?

    init?(from style: TextStyle) {
        // Drop empty styles so we don't write `{fontId: null, colorId: null}`
        // when the user hasn't picked anything.
        if style.isEmpty { return nil }
        self.fontId = style.fontId
        self.colorId = style.colorId
    }

    func toTextStyle() -> TextStyle {
        TextStyle(fontId: fontId, colorId: colorId)
    }
}
