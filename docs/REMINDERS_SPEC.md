# Reminders — design spec (draft)

**Status:** draft for review (Jon to sign off before any code).
**Scope:** v1 reminder feature for DailyCadence Phase 1, with a phased path to v1.1 / v2.
**Goal:** match iOS Reminders' core value (push at the right time, simple to capture) and exceed it on **longitudinal memory** — every reminder becomes a record that connects to past entries on the same topic via tags + search.

This document supersedes nothing yet. When the feature ships, the relevant sections fold into `docs/FEATURES.md` and this file gets archived.

---

## 1. What this is (and isn't)

A reminder in DailyCadence is **a note with a future `occurred_at` and one or more notification offsets**. It is not a separate entity, not a separate table, not a separate `NoteType`.

Three reasons to keep it as "a note that fires later":

1. **Reminders carry context.** Doctor appointments have a location and reason. Car maintenance reminders have receipts and photos. Annual anniversaries have prior years' photos. All of that is already what a note holds — body, media, type, background.
2. **The schema already supports it.** `notes_init.sql` shipped with `occurred_at` (nullable; future = reminder), `notification_offsets int[]`, `completed_at`, `cancelled_at`, `rescheduled_from_id`, and a partial index `notes_notification_due_idx` for the firing query. Past-Jon designed for this.
3. **It composes with everything else.** Search "dental" and the timeline shows last year's visit notes alongside next month's reminder. No special-case query.

What's *new* in this spec, beyond what's already in the schema:

- **Tags** (free-form, suggestion-ranked). The connective tissue Jon described in the planning conversation.
- **Recurrence** (none / yearly / monthly / weekly / daily / interval). Schema has no `repeat_rule` column today.
- **Local notification scheduler + permission flow.** No iOS notification code exists today.
- **A third FAB action** ("Reminder") that opens the editor with the schedule slot focused.
- **Reminder-aware editor states** (overdue, fired, completed, recurring-next, rescheduled).
- **Two new note types** (`appointment`, `milestone`) — the only two whose UI behavior justifies a type-axis distinction.

What's deliberately **out of scope for v1**:

- Server-side push (APNs via Edge Function). Local-only for v1; revisit when multi-device or shared reminders appear.
- Location-based geofencing triggers. Location stored as text in v1.
- Domain templates with predictive cadence (the "next oil change at 130,000 miles" use case). v3 / maybe never.
- Per-tag colors, tag rename UI, tag-only timeline filter.

---

## 2. Schema — what's already there

From `supabase/migrations/20260427000001_notes_init.sql` (verified, line refs in parens):

| column                          | type             | role |
|---------------------------------|------------------|------|
| `occurred_at`                   | `timestamptz`    | future = reminder, past = journal, NULL = evergreen (line 266) |
| `notification_offsets`          | `int[]`          | minutes-before-`occurred_at` to fire (line 282) |
| `completed_at`                  | `timestamptz`    | done state (line 274) |
| `cancelled_at`                  | `timestamptz`    | "didn't happen as planned" state (line 275) |
| `rescheduled_from_id`           | `uuid → notes`   | audit chain when user moves a note's date (line 279) |
| `notes_notification_due_idx`    | partial idx      | scheduling query (line 361) |

The partial index already excludes deleted, completed, and cancelled rows — so the device can issue a single `select id, occurred_at, notification_offsets from notes where occurred_at > now() and notification_offsets is not null and …` to get its scheduling worklist on app launch.

## 3. Schema — what we add

A single migration: `2026MMDD000001_reminders.sql`.

```sql
-- Tags: free-form, lowercased, hyphenated. GIN index for the tag-search query.
alter table public.notes
    add column if not exists tags text[] not null default '{}';

create index if not exists notes_tags_gin_idx
    on public.notes using gin (tags)
    where deleted_at is null;

-- Recurrence: jsonb so we can grow the rule shape without future migrations.
alter table public.notes
    add column if not exists repeat_rule jsonb;

-- Recurrence audit: when a recurring reminder spawns its next occurrence,
-- the new row points back to the prior row. Distinct from
-- rescheduled_from_id (user-initiated date move) so timelines can show the
-- two cases differently.
alter table public.notes
    add column if not exists recurred_from_id uuid
        references public.notes(id) on delete set null;

-- New system note types (follows the existing pattern in
-- add_recipe_note_type.sql / add_pets_note_type.sql / add_book_note_type.sql).
insert into public.note_types (slug, display_name, color_hex, icon, structured_data_schema)
values
    ('appointment', 'Appointment', '#5C7AA0', 'calendar.badge.clock', '{"fields": []}'::jsonb),
    ('milestone',   'Milestone',   '#A66E8E', 'star.circle',         '{"fields": []}'::jsonb)
on conflict do nothing;
```

(Color hexes + icons are placeholders; will be reconciled against `design/claude-design-system/colors_and_type.css` and `NoteType.swift` before the migration lands.)

**`repeat_rule` shape (v1):**

```json
{
  "kind": "yearly" | "monthly" | "weekly" | "daily" | "interval_days",
  "interval": 1,
  "anchor": "due"
}
```

- `kind` = the cadence family.
- `interval` = how many cadence-units between occurrences (e.g., `interval_days` + `interval: 90` = "every 90 days").
- `anchor` = `"due"` for v1. v2 adds `"completion"` so "every 90 days from when I marked it done" works.

Unknown `kind` values are treated as no-repeat by the iOS client (forward-compat for future additions).

**No new tables, no new RLS work.** Tags and recurrence both ride on the existing `notes` row, so the existing `notes_select` / `notes_update` / `notes_insert` policies already cover them.

---

## 4. iOS architecture

### 4.1 ReminderScheduler protocol

Mirrors the `MediaStorage` pattern in `Services/MediaStorage.swift`: a protocol with a swappable concrete impl behind it. Phase 1 wires the local impl; v1.1 adds a remote impl alongside.

```swift
protocol ReminderScheduler: Sendable {
    /// Re-syncs all currently-scheduled OS notifications to match the
    /// notes the timeline knows about. Idempotent. Called on:
    ///   - app launch (after auth + first sync)
    ///   - significantTimeChange (midnight rollover)
    ///   - scenePhase → .active
    ///   - any note insert / update / delete that touches occurred_at,
    ///     notification_offsets, completed_at, cancelled_at, deleted_at,
    ///     or repeat_rule.
    func refreshAll() async

    /// Drops all scheduled notifications for the given note. Used on
    /// delete/cancel; cheaper than a full refresh.
    func cancel(noteId: UUID) async

    /// Permission helper. Invoked on first attempt to set notification
    /// offsets on a note (lazy prompt).
    func requestPermissionIfNeeded() async -> Bool
}
```

### 4.2 LocalReminderScheduler (v1)

Backed by `UNUserNotificationCenter`.

- One `UNNotificationRequest` per (noteId, offset) pair. Stable identifier: `"reminder.{noteId}.{offsetMinutes}"`. Stable IDs let `refreshAll()` add/replace/remove without bookkeeping a side table.
- Trigger: `UNCalendarNotificationTrigger` from `(occurred_at − offset)` resolved into `DateComponents` in the user's local time zone. (`UNTimeIntervalNotificationTrigger` would drift if the device sleeps; calendar trigger fires at the wall-clock target.)
- iOS caps a single app at ~64 pending local notifications. A user with 64 reminders × 3 offsets = 192 requests would overflow. Mitigation: register only the next ~32 occurrences, prefer the soonest; re-register on every `refreshAll()`. v1 ships with that limit and a TODO; in practice a Phase-1 user is far below it.
- Notification `content.userInfo` carries `noteId`. Tapping a delivered notification deep-links to the note in the editor (handled by `RootView` via `UNUserNotificationCenterDelegate`).

### 4.3 Permission flow

- We **don't** ask for notification permission on first launch. Cold-prompting is the worst practice.
- We ask the moment the user toggles their first notification-offset chip in the reminder editor. If they deny, the chip switches to a soft "notifications off — enable in Settings" link state and the reminder still saves (just doesn't fire).
- Settings screen surfaces a Notifications row reflecting current OS authorization.

### 4.4 Recurrence — next-occurrence spawning

When a recurring reminder is completed (or its time has passed without completion), the device spawns the **next** occurrence as a new note row, with:

- All content fields (title, body, type, background, tags, media refs) **copied** from the prior row.
- `occurred_at` advanced by the `repeat_rule`.
- `notification_offsets` carried forward.
- `completed_at`, `cancelled_at` cleared.
- `recurred_from_id` set to the prior row's id.
- `repeat_rule` carried forward.

This is what unlocks the "find last dental visit" use case: each year's annual reminder is its own note, with its own attached photos and notes from that visit. `recurred_from_id` walks the chain backward.

**Spawn triggers (in priority order):**

1. User marks a recurring reminder complete → spawn immediately.
2. Daily midnight refresh (`UIApplication.significantTimeChangeNotification`, already subscribed by `TimelineStore`) walks recurring reminders past their `occurred_at` that have no completion or cancellation and no descendant. Spawn lazily.

Idempotency: the spawn check is "has any row with `recurred_from_id = thisId` already been created?" — if yes, skip.

### 4.5 Scheduler refresh hooks

Wired into existing services:

- `TimelineStore` already observes `significantTimeChange` and `scenePhase`. We add `await scheduler.refreshAll()` to those handlers.
- `NotesRepository.upsert(...)` and `delete(...)` post a `Notification.Name.notesDidChange` (or call the scheduler directly via DI). On any change, scheduler debounces 200ms then runs `refreshAll()`.
- App launch: after `AuthStore` resolves a session and the first timeline page loads, kick `refreshAll()`.

---

## 5. Tags

Tag and type are **complementary, not redundant**. Type = the broad shape with visual identity (one per note). Tags = topic / sub-category / context (many per note). For the dental use case: `note_type = appointment` + `tags = [dental, dr-park, cleaning]`. Searching `#dental` returns every dental-tagged note across all types and dates.

### 5.1 Model

- `notes.tags text[]` (lowercased, hyphenated, alphanumeric + hyphen only). Display layer title-cases for chips.
- Empty array by default. No tags table — the column is the source of truth in v1. (We can add a derived `tags` materialized view later if a tag-management UI needs counts.)
- Validation: max 8 tags per note, max 32 chars per tag. Both enforced client-side; soft-enforced server-side via a check constraint.

### 5.2 Built-in starter set

Always available in the suggestion picker, always last in ranking. Hidden until typed-matched or used at least once, so a fresh user doesn't see an imposed taxonomy.

```
dental, medical, vision, car, home, bills, subscription,
travel, work, tax, gift, pets-vet, kids
```

Trimmed from a larger draft: `birthday` and `anniversary` are gone because the new `milestone` note type covers them. The starter set lives in code (not the database) because it's a UX seed, not a data fixture; clients can ship updated sets without a migration.

### 5.3 Suggestion ranking

When the user opens the tag picker, suggestions appear in this order:

1. **Recently used** (last 5 distinct tags this user has applied) — shown when input is empty, mirrors the emoji-recent pattern in `EmojiPickerSheet`.
2. **Frequency-ranked from this user's history** — substring-matched against typed input, ordered by usage count.
3. **Built-ins** — substring-matched against typed input, only those not already in groups 1–2.
4. **Create new** — if the typed string is a valid tag and doesn't match any of the above, a "Create '#typed-string'" row at the bottom.

Frequency + recency are computed client-side from the local SwiftData cache (no server query). Cheap.

**Type-aware ranking.** When the editor's current `note_type` is `appointment`, suggestion ranking gives extra weight to tags previously used on `appointment`-typed notes (vs the user's all-time history). Same trick for `milestone`. Lightweight: still client-side, still local. This is what makes "I'm logging an appointment" feel different from "I'm logging a workout" without the user having to do anything.

### 5.4 Auto-suggest from note content

When the user enters the reminder editor with a title (e.g., "Dental cleaning at Dr. Park"), we run a substring match of the title against (built-ins ∪ user history) and surface the top 1–2 matches as a single non-modal "Suggested: #dental" chip above the tag picker. One tap accepts; tap-and-hold dismisses for that note.

Tiny synonym table covers the obvious aliases: `tooth/teeth → dental`, `doctor/dr → medical`, `eyeglasses/glasses/lenses → vision`, etc. ~20 entries hand-curated, lives in code.

This is the "feels smart without ML" win Jon called out in conversation. Cheap, deterministic, easy to remove if it gets noisy.

### 5.5 Normalization

- Input "Dental Cleaning" → stored `dental-cleaning`, displayed `Dental cleaning`.
- Input "Dental " (trailing space) → `dental`.
- Input "Dental!" → reject with inline error ("letters, numbers, and hyphens only").
- Case-insensitive deduplication: typing `Dental` when `dental` is already present is a no-op.

---

## 6. FAB UX

The FAB on `TimelineScreen` is already a SwiftUI `Menu` (`TimelineScreen.swift:310`) with `FABAppearance` as the label. We add a third menu item.

**Menu, top-to-bottom:**
1. **Note** (text icon) — current text-note flow.
2. **Photo or video** (photo icon) — current media flow.
3. **Reminder** (bell icon, new) — opens the note editor with:
   - `NoteType` defaulted to **`appointment`** (the broad shape that covers most reminder use cases — visits, deadlines, follow-ups). User can switch via the type chip; `milestone` is one tap away for birthdays / anniversaries.
   - `occurred_at` set to "tomorrow at 9:00 AM" (user adjusts).
   - Notification offsets prefilled via the **time-horizon cascade** (see §7.1) — for "tomorrow 9 AM" that's `1 day before` + `1 hour before`. As the user moves the date, the cascade re-suggests until the user manually edits the chips.
   - The schedule slot expanded and focused.
   - The tag input prominent and ready to receive a tag — **no pre-filled tag**. The first tag press surfaces the suggestion picker, which is the right teaching moment.

Reminder is **not** a `NoteType`. It's an editor entry-point that pre-configures the note for time-based use. Once saved, the resulting note's `note_type` is whatever the user picked — same as any other note.

If the user deletes the schedule and offsets while editing, the note saves as a regular note (no `occurred_at`, no offsets). No special case needed.

---

## 7. Reminder editor — slots + states

### 7.1 New slots in `NoteEditorScreen`

- **Schedule chip** ("Tomorrow, 9:00 AM"). Tap → `DateTimePickerSheet` (`.medium` detent). Long-press → "Clear schedule".
- **Notification offsets chips** (multi-select). Presets: `1 month`, `1 week`, `1 day`, `1 hour`, `15 min`, `at time`. "Custom" opens an inline duration picker. Multi-select, shown as a wrap row under the schedule chip.

  **Time-horizon cascade default.** Chip selection auto-updates when the schedule changes, scaled to how far away the event is:

  | event is …       | suggested offsets                             |
  |------------------|-----------------------------------------------|
  | < 24 hours away  | `1 hour before` + `at time`                   |
  | 1–7 days away    | `1 day before` + `1 hour before`              |
  | 7–30 days away   | `1 week before` + `1 day before` + `1 hour before` |
  | > 30 days away   | `1 month before` + `1 week before` + `1 day before` |

  Once the user manually toggles any chip on this note, the cascade stops auto-suggesting (sticky intent — we never override what the user explicitly set). The cascade is a deliberate improvement over iOS Reminders' bare "at time" default, which silently fails the most common use case (you get pinged when you're already supposed to be there).

- **Repeat chip** ("Doesn't repeat" / "Yearly" / "Every 90 days" / etc.). Tap → `RepeatPickerSheet` (`.medium` detent) with cadence rows + "Custom interval".
- **Tag input** (always present, not reminder-specific). Token-style chip row + text field. Typing surfaces the suggestion picker described in §5.3.
- **Location** (optional, free text). Plain text field with a 'globe' SF Symbol leading. v2 promotes this to a real address field with geocoding for geofencing; v1 is just a label.

### 7.2 States

| state          | trigger                                                  | UI |
|----------------|----------------------------------------------------------|----|
| draft          | user is composing                                        | normal editor |
| scheduled      | saved with future `occurred_at`                          | timeline shows the card on the scheduled day with a `bell` accent |
| fired          | a notification offset has fired                          | card shows "Reminded {relative time}" subtitle |
| overdue        | `occurred_at` < now and not completed/cancelled          | card shows red `clock.badge.exclamationmark` accent + "Overdue" subtitle; long-press reveals "Mark done", "Reschedule", "Cancel" |
| completed      | user marks done                                          | stays on the timeline on its scheduled day as a journal entry; bell + offset chips disappear, "Completed {relative time}" subtitle replaces them; body / media / tags preserved; spawns next occurrence if recurring |
| cancelled      | user marks cancelled                                     | stays on the timeline on its scheduled day as a journal entry; gray card, "Cancelled" subtitle; body / media / tags preserved |
| recurring-next | spawned from a parent on completion or midnight refresh  | identical to `scheduled`; back-link on long-press shows "Previous: {date}" → opens prior occurrence |
| rescheduled    | user moves the date                                      | new row with `rescheduled_from_id`; old row gets `cancelled_at`; timeline shows "Moved to {date}" indicator on the old row |

Long-press on a reminder card reveals a context menu with: **Mark done**, **Reschedule**, **Cancel**, **Delete**, plus the existing pin/share/etc. items.

### 7.3 Where completed and cancelled reminders live

**They stay on the timeline on their scheduled date, as journal entries.** The reminder-specific UI (bell icon, notification-offset chips, repeat chip) hides; the rest of the note (title, body, media, type, tags, background) is preserved verbatim. A small "Completed {relative time}" or "Cancelled" subtitle replaces the bell.

This is a deliberate departure from iOS Reminders / Things / Todoist, which all archive completed items into a separate "Done" surface. Our timeline is dated and our value prop is longitudinal memory — fragmenting completed reminders into a separate view defeats the whole point. Searching `#dental` in 2027 should surface the completed dental appointment from 2026 as a journal entry without the user having to know about a Completed view.

**Overdue reminders** (past `occurred_at`, no completion, no cancellation) stay loud on the timeline with a red accent until the user explicitly marks Done / Cancelled / Reschedule. No auto-sweep; user agency.

---

## 8. Special days (anniversaries, birthdays, etc.)

Same primitive — a note with `occurred_at` and a yearly `repeat_rule`. Two small UX additions:

- **A single new `milestone` note type** (added in the migration alongside `appointment`). Distinct icon + pigment. Tags differentiate the kind: `#wedding-anniversary`, `#friend-birthday`, `#work-anniversary`, etc.

  Why one type instead of two (birthday + anniversary): they share identical UI behavior — annual recurrence + year counter. Splitting them into two types only buys styling differentiation, which tags already provide. Tags also handle granularity (`#dad-birthday` vs `#wedding-anniversary`) without proliferating types.

- **Year counter on the card.** When a `milestone`-typed note's `recurred_from_id` chain depth ≥ 1, the card shows "Year {N}" or "{N} years!" in a small badge. Computed client-side from chain length; no schema work.

The eyewear-plan-expiry case isn't a milestone — it's a recurring `appointment` tagged `#vision`, with notification offsets at 30 days / 7 days / 1 day before. Fires when the plan year is up and the user hasn't used their benefits.

---

## 9. Phasing

**v1 (this spec — single PR target):**
- Schema migration: `tags`, `repeat_rule`, `recurred_from_id`, plus the `appointment` + `milestone` `note_types` INSERTs.
- iOS: `ReminderScheduler` protocol + `LocalReminderScheduler` impl, FAB menu item, editor slots, tag input + suggestion ranking, reminder card states, recurrence next-spawn (on complete + midnight).
- Onboarding: connect the existing `RemindersIllustration` to a one-screen "we'll only ping you about reminders you set" message gated to the notification permission prompt.
- FEATURES.md: new "Reminders" section.
- PROGRESS.md: phase entry tracking the rollout.

**v1.1 (fast follow, 1–2 weeks after v1):**
- Server-side push: Edge Function watches `notes` for upcoming triggers, sends APNs. Device registers a token in a `device_tokens` table. Local + remote dedupe by stable notification id (`"reminder.{noteId}.{offsetMinutes}"`).
- Auto-suggest from content (the synonym table approach in §5.4) if not shipped in v1 cleanly.

**v2 (next quarter):**
- Recurrence anchored on completion (`anchor: "completion"` in `repeat_rule`).
- Geofenced location triggers.
- Snooze + mark-done notification actions (interactive notifications).
- Tag rename / merge UI in Settings.
- Additional note types if real usage shows a category needs distinct UI behavior (not just styling).

**v3 (or skip):**
- Domain templates with structured data and predictive next-due (the "next oil change at 130k miles" flow). High build cost, narrow audience. Defer until requested.

---

## 10. Decisions log

Resolved in the Apr 30 / May 1 planning conversation. Recorded here so the rationale travels with the spec.

1. **New note types: `appointment` + `milestone` only.** Trimmed from a six-type proposal (`medical`, `auto`, `vision`, `appointment`, `birthday`, `anniversary`). Rationale: each new type costs a color + icon in the design system; the two we keep are justified by *distinct UI behavior* (appointment overdue states; milestone year counter), while the others would only add styling — that's what tags are for.
2. **Tag and type are complementary.** Type = broad shape with visual identity. Tags = topic / sub-category / context. Tag suggestion ranking is type-aware (an `appointment` note weights prior `appointment` tags higher).
3. **No pre-filled tag on FAB → Reminder.** Empty input. First tap surfaces the picker, which is the right teaching moment.
4. **Notification default = time-horizon cascade**, not iOS Reminders' "at time". Cascade: `<24h` → 1h+at-time; `1–7d` → 1d+1h; `7–30d` → 1w+1d+1h; `>30d` → 1mo+1w+1d. Re-suggests on schedule change until the user manually edits chips (sticky intent).
5. **Completed / cancelled reminders stay on the timeline** as journal entries on their scheduled date — *not* archived to a separate Done view. The reminder UI hides; body / media / tags preserved. Departure from iOS Reminders / Things / Todoist; justified by our dated-timeline model and the longitudinal-memory value prop.
6. **One PR.** Tags + reminders ship together. Tag system without reminders is a dangling feature; the spec is sized to ship as a single feature.

## 11. Post-sign-off — artifacts produced (2026-05-01)

Jon signed off on this spec on 2026-05-01. The following are now in the repo:

- **Migration** — [`supabase/migrations/20260501000001_reminders.sql`](../supabase/migrations/20260501000001_reminders.sql) (drafted; not yet applied). Adds `tags`, `repeat_rule`, `recurred_from_id`, plus the `appointment` + `milestone` system note types.
- **PROGRESS.md entry** — narrative date update + 🚧 In flight bullet referencing this spec and the migration.
- **Appendix A** (below) — implementation plan in six review-sized chunks.
- **Appendix B** (below) — draft FEATURES.md "Reminders" section, written current-tense; gets cut/pasted into the canonical FEATURES.md when Chunk 6 lands.

No Swift until Jon kicks off Chunk 1.

---

## Appendix A — Implementation plan

Six review-sized chunks. Each is one PR, sequenced so every chunk leaves the app in a green-tests, ship-able state. The user-visible feature only fully works after Chunk 6, but no chunk regresses what's already shipped.

### Chunk 1 — Schema + design tokens

**Goal:** land the foundation; nothing user-visible.

- Apply [`20260501000001_reminders.sql`](../supabase/migrations/20260501000001_reminders.sql) to dev DB; smoke-test by inserting/selecting rows touching the new columns.
- Reconcile the migration's placeholder `color_hex` + `icon` for `appointment` and `milestone` against `design/claude-design-system/colors_and_type.css` and `apps/ios/DailyCadence/DailyCadence/Models/NoteType.swift`. If new design tokens are needed (`Color.DS.appointment`, `Color.DS.milestone`), add them to `Resources/primary-palettes.json` + `DesignSystem/Tokens/Colors.swift` in this PR.
- Extend `NoteType` enum cases for `appointment` + `milestone`, with the design tokens wired up.
- Confirm no existing query / view breaks with the new columns (tags defaults to `'{}'`, others nullable).

**Tests:** schema migration is re-runnable; `NoteType` initializers resolve the new slugs to the new enum cases.

**Out:** no notification code, no editor work, no tag input.

### Chunk 2 — `ReminderScheduler` protocol + `LocalReminderScheduler`

**Goal:** scheduling infrastructure works end-to-end, even though no editor surfaces use it yet.

- New `Services/ReminderScheduler.swift` — protocol per spec §4.1.
- New `Services/LocalReminderScheduler.swift` — `UNUserNotificationCenter`-backed impl per §4.2.
- New `Services/ReminderOffsetCascade.swift` — pure helper that maps a `Date` to the suggested offset set (the time-horizon table in §7.1).
- Permission flow per §4.3 — lazy prompt, `requestPermissionIfNeeded()`, soft-fail if denied.
- `RootView` gains a `UNUserNotificationCenterDelegate` that deep-links a tapped notification to the corresponding note.
- Wire the scheduler refresh hooks per §4.5 — `TimelineStore.significantTimeChange` + `scenePhase` + post-write debounce.
- Stable identifier scheme `"reminder.{noteId}.{offsetMinutes}"` for idempotent re-registration.

**Tests:** identifier generation; cascade computation across all four time-horizon ranges; ~32-occurrence cap policy when over-budget; idempotent `refreshAll()` (running it twice doesn't double-schedule).

**Out:** no editor UI for setting offsets — testing is via direct SwiftData / SQL inserts.

### Chunk 3 — Editor slots: schedule, offsets, repeat, location

**Goal:** a power user can manually create / edit a reminder via the existing note editor.

- New components: `ScheduleChip`, `OffsetChipsRow`, `RepeatChip`, `RepeatPickerSheet`, `DateTimePickerSheet`, `LocationField`.
- Wire into `NoteEditorScreen` and `MediaNoteEditorScreen` — slots appear above the body editor, collapsed when no schedule is set.
- Sticky-intent flag — per-note bool (in `NoteDraftStore`) tracking whether the user has manually toggled offsets on this note. Cascade re-suggestion stops once true.
- `RepeatPickerSheet` writes to the new `repeat_rule jsonb` column.

**Tests:** cascade re-suggestion behavior under schedule changes (auto-update vs sticky); offset chip multi-select; repeat-rule encode/decode round-trip.

**Out:** no FAB Reminder action yet (entry-point is via the existing Note FAB action + manually setting a schedule). No tags. No card state changes.

### Chunk 4 — Tags

**Goal:** tags work for any note (not reminder-specific).

- New `Models/Tag.swift` — normalization + validation rules per spec §5.5.
- New `Services/TagSuggestionRanker.swift` — recent + frequency + built-ins + type-aware weighting per §5.3.
- New component: `TagInput` (token chip row + input field + suggestion picker sheet).
- Built-in starter set as a `TagCatalog` constant in code — the 13-tag list per §5.2.
- Wire into `NoteEditorScreen` and `MediaNoteEditorScreen`.

**Tests:** normalization edge cases (case, spaces, invalid chars); ranking correctness (recent > frequency > built-ins > create-new); type-aware boost.

**Out:** no auto-suggest from content yet (Chunk 6).

### Chunk 5 — FAB Reminder action + onboarding pre-permission

**Goal:** reminders are a first-class user-facing feature with discoverable entry.

- Add bell-icon "Reminder" item to the FAB Menu in `TimelineScreen.swift:310`.
- Pre-config the editor when entered via this path: `note_type = appointment`, `occurred_at = tomorrow 9:00 AM`, offsets via cascade, schedule slot focused, tag input ready (no pre-filled tag).
- Connect the existing [`Features/OnboardingFlow/RemindersIllustration.swift`](../apps/ios/DailyCadence/DailyCadence/Features/OnboardingFlow/RemindersIllustration.swift) to a one-screen pre-permission message: "We'll only ping you about reminders you set." Calls `requestPermissionIfNeeded()` on Continue.
- Settings → Notifications row reflecting OS authorization state.

**Tests:** FAB menu has three items; FAB → Reminder produces a draft with the expected pre-config; permission prompt fires once and is replayable.

### Chunk 6 — Card states + recurrence spawning + content auto-suggest + FEATURES.md

**Goal:** v1 is feature-complete and ready for TestFlight.

- Card state rendering per §7.2 (scheduled / fired / overdue / completed / cancelled / recurring-next / rescheduled). Long-press context menu: Mark done / Reschedule / Cancel.
- Year counter computation (`recurred_from_id` chain depth) for `milestone` cards.
- Recurrence next-occurrence spawning per §4.4 — on completion (immediate) + on midnight refresh (lazy sweep in `TimelineStore`).
- Tag auto-suggest from note content per §5.4 — synonym table + substring match + the "Suggested: #tag" non-modal chip.
- Move Appendix B (below) into the canonical `docs/FEATURES.md` as a new "Reminders" section.
- Update `PROGRESS.md` ✅ Shipped.

**Tests:** state transitions; spawn idempotency (running midnight refresh twice doesn't double-spawn); year-counter math; auto-suggest synonym matching.

**After Chunk 6:** Reminders v1 ships.

---

## Appendix B — FEATURES.md draft section

The text below is the canonical "Reminders" section, written current-tense. It gets cut/pasted into `docs/FEATURES.md` (likely after the "Note editor (media)" section) when Chunk 6 lands. Until then, this appendix is the authoritative source.

---

## Reminders

A reminder in DailyCadence is a regular note with a future `occurred_at` and one or more notification offsets. There is no separate "reminder" entity — reminders compose with everything else (type, body, media, tags, backgrounds) and search the same way as journal entries.

### FAB → Reminder

The FAB on the Today screen opens a Menu with three actions: **Note**, **Photo or video**, **Reminder**. Tapping Reminder opens the note editor pre-configured for time-anchored use:

- Note type defaults to `appointment` (broad shape covering medical visits, vehicle service, deadlines, follow-ups). The user can switch via the type chip; `milestone` is one tap away for birthdays / anniversaries.
- `occurred_at` defaults to **Tomorrow, 9:00 AM**.
- Notification offsets prefilled via the time-horizon cascade (see below).
- The schedule slot is expanded and focused.
- The tag input is prominent and ready to receive a tag — no pre-filled tag.

If the user clears the schedule and offsets while editing, the note saves as a regular note (no `occurred_at`, no offsets).

### Schedule + notification offsets

The editor exposes four reminder-specific slots (all optional):

- **Schedule chip** — date + time picker. Long-press clears.
- **Notification offsets** — multi-select chip row. Presets: `1 month before`, `1 week before`, `1 day before`, `1 hour before`, `15 min before`, `at time`. "Custom" opens an inline duration picker.
- **Repeat chip** — recurrence rule. Cadences: `Doesn't repeat`, `Daily`, `Weekly`, `Monthly`, `Yearly`, `Every N days`.
- **Location** — free-text field with a globe glyph. (v1 is a label only; geofencing is future.)

**Time-horizon cascade.** When the user sets or changes the schedule, the offset chips auto-suggest a cascade scaled to how far away the event is:

| event is …       | suggested offsets                                    |
|------------------|------------------------------------------------------|
| < 24 hours       | `1 hour before` + `at time`                          |
| 1–7 days         | `1 day before` + `1 hour before`                     |
| 7–30 days        | `1 week before` + `1 day before` + `1 hour before`   |
| > 30 days        | `1 month before` + `1 week before` + `1 day before`  |

Once the user manually toggles any chip on this reminder, the cascade stops re-suggesting (sticky intent — DailyCadence never overrides what the user explicitly set). This is a deliberate improvement over iOS Reminders' bare "at time" default.

### Notifications

Local notifications via `UNUserNotificationCenter`. We never cold-prompt for permission — the OS prompt fires the moment the user toggles their first notification offset on a note. If denied, the chip switches to a soft "notifications off" state with a Settings deep-link, and the reminder still saves (it just won't fire). Notification taps deep-link to the originating note.

Identifier scheme is stable per (note, offset) so re-scheduling on app launch is idempotent. iOS caps each app at ~64 pending local notifications; DailyCadence prefers the soonest offsets when over-budget and re-registers on every refresh, on `significantTimeChange` (midnight rollover), and on note write.

### Tags

Free-form tags (`#dental`, `#dr-park`, `#tax-2026`) attach to any note, not just reminders. Lowercase, hyphenated, alphanumeric — typed in any case, stored normalized, displayed title-cased.

The tag input surfaces a suggestion picker when focused. Suggestions are ranked: recently used > the user's frequency-ranked history > a built-in starter set (`dental`, `medical`, `vision`, `car`, `home`, `bills`, `subscription`, `travel`, `work`, `tax`, `gift`, `pets-vet`, `kids`) > a "Create '#typed-string'" row at the bottom. Suggestions are type-aware — when the editor's note type is `appointment`, tags previously used on `appointment`-typed notes weight higher than the user's all-time history.

When the user is editing a note with a title that obviously matches an existing tag (e.g., "Dental cleaning at Dr. Park"), a single non-modal "Suggested: #dental" chip surfaces above the tag input. One tap accepts. A small synonym table covers the obvious aliases (`tooth → dental`, `dr → medical`, `glasses → vision`).

Validation: max 8 tags per note, max 32 chars per tag.

### Recurrence

Recurring reminders are defined by a `repeat_rule` of the form `{kind: yearly|monthly|weekly|daily|interval_days, interval: N, anchor: due}`. When a recurring reminder is completed, the device immediately spawns the **next occurrence as a new note row** — every content field copied (title, body, type, background, tags, media), `occurred_at` advanced by the rule, completion / cancellation cleared, and `recurred_from_id` set to the prior row's id. A daily midnight sweep handles recurring reminders past their time that the user never explicitly completed.

This is what makes the longitudinal-memory pattern work: searching `#dental` in 2027 surfaces both 2026's completed appointment (with its attached photos and notes) and the upcoming 2027 reminder. The chain walks backward via `recurred_from_id`.

### Reminder card states on the timeline

A reminder appears as a card on its scheduled day, with state-dependent affordances:

- **Scheduled** — bell accent on the card.
- **Fired** — "Reminded {relative time}" subtitle once a notification offset has gone off.
- **Overdue** — red accent + "Overdue" subtitle when `occurred_at` has passed without completion or cancellation. Stays loud until the user explicitly marks Done / Cancelled / Reschedule. No auto-sweep.
- **Completed** — bell + offset chips disappear; card transforms into a regular journal entry on its scheduled day with a "Completed {relative time}" subtitle. Body / media / tags preserved verbatim.
- **Cancelled** — same idea: stays on the timeline as a journal entry, gray styling, "Cancelled" subtitle.
- **Recurring-next** — looks identical to Scheduled; long-press shows "Previous: {date}" linking back to the prior occurrence.
- **Rescheduled** — moving the date creates a new row (linked via `rescheduled_from_id`); the old row gets `cancelled_at` and a "Moved to {date}" indicator on the timeline.

Long-press on any reminder card reveals: **Mark done**, **Reschedule**, **Cancel**, **Delete**, plus the existing pin/share/etc. items.

**Why completed reminders stay on the timeline** (rather than archiving to a separate Done view, like iOS Reminders / Things / Todoist): the DailyCadence timeline is dated, and the value prop is longitudinal memory. A completed dental appointment from 2026 *is* the journal entry for that day. Fragmenting it into a separate Completed view would defeat the point.

### Special days (anniversaries, birthdays, etc.)

Special days use the `milestone` note type — same primitive as a reminder, plus a yearly recurrence rule. Tags differentiate the kind: `#wedding-anniversary`, `#friend-birthday`, `#work-anniversary`, etc. (One type, not two, because birthdays and anniversaries share identical UI behavior; tags carry granularity.)

A `milestone`-typed note shows a **year counter** badge ("Year 3", "10 years!") computed client-side from the `recurred_from_id` chain depth.

### Onboarding

The pre-permission onboarding screen (page 5 of the onboarding flow, illustrated by `RemindersIllustration`) explains: "We'll only ping you about reminders you set." Tapping Continue triggers the OS notification permission prompt; declining is non-blocking — reminders still save, they just don't fire push.
