-- =============================================================================
-- Migration: reminders + tags
-- =============================================================================
-- Adds the schema scaffolding for the v1 Reminders feature. Spec lives at
-- `docs/REMINDERS_SPEC.md`; this migration is its §3.
--
-- Four shape changes:
--
--   1. `notes.tags text[]` — free-form tag system (lowercased, hyphenated).
--      GIN index for tag-search queries (`where tags @> array['dental']`).
--      Per-element validation (lowercase + alphanumeric + hyphen, max 32
--      chars) is a client concern; the server enforces only the per-row
--      cardinality cap (≤ 8 tags) since CHECK constraints can't subquery
--      into `unnest(...)` in standard Postgres.
--
--   2. `notes.repeat_rule jsonb` — recurrence definition for repeating
--      reminders. JSONB so the rule shape can grow (anchor='completion',
--      until-dates, monthly-by-day, etc.) without future migrations.
--      v1 shape: {"kind": "yearly|monthly|weekly|daily|interval_days",
--                 "interval": int, "anchor": "due"}.
--      Unknown `kind` values are forward-compat — clients treat them as
--      no-repeat.
--
--   3. `notes.recurred_from_id uuid` — recurrence audit chain. When a
--      recurring reminder is completed (or its time passes without
--      completion), the device spawns the next occurrence as a *new* row
--      pointing back to the prior one via this column. Distinct from
--      `rescheduled_from_id` (user-initiated date moves) so timeline UI
--      can present the two cases differently. The chain is what makes the
--      "find last dental visit" longitudinal-search use case work
--      naturally — each year's occurrence is its own row with its own
--      attached photos and notes.
--
--   4. Two new system `note_types`:
--        - `appointment` — broad shape for time-anchored events
--          (medical, vehicle service, deadlines, follow-ups). Cards gain
--          overdue / fired / completed states keyed off this type.
--        - `milestone` — annual recurring events (birthdays,
--          anniversaries, etc.). Cards render a "Year N" counter
--          computed from `recurred_from_id` chain depth.
--
--      Other categories (`medical`, `auto`, `vision`, `dental`, etc.)
--      deliberately live as user-applied tags rather than note types —
--      they would add styling but not behavior, and inflate the design-
--      system color + icon budget. The two types we add are justified by
--      *distinct UI behavior*; tags carry the rest.
--
-- Re-runnable: every statement is `if not exists` / `on conflict do
-- nothing`. Safe to apply against an already-migrated database.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. tags
-- -----------------------------------------------------------------------------

alter table public.notes
    add column if not exists tags text[] not null default '{}';

-- GIN index for tag-search queries. Partial on `deleted_at is null` to
-- match the other notes indexes and keep the index lean (no point
-- indexing soft-deleted rows).
create index if not exists notes_tags_gin_idx
    on public.notes using gin (tags)
    where deleted_at is null;

-- Server-side cardinality cap. Per-element validation (lowercase /
-- alphanumeric / hyphen / max-length) is enforced client-side; CHECK
-- constraints can't subquery `unnest(...)` so we don't try to enforce
-- per-element rules here. A 100-char tag won't break anything; it just
-- looks ugly in the UI, and the client prevents the input from happening.
alter table public.notes
    drop constraint if exists notes_tags_cardinality;
alter table public.notes
    add constraint notes_tags_cardinality check (cardinality(tags) <= 8);


-- -----------------------------------------------------------------------------
-- 2. repeat_rule
-- -----------------------------------------------------------------------------

alter table public.notes
    add column if not exists repeat_rule jsonb;


-- -----------------------------------------------------------------------------
-- 3. recurred_from_id
-- -----------------------------------------------------------------------------

alter table public.notes
    add column if not exists recurred_from_id uuid
        references public.notes(id) on delete set null;

-- Index for the "walk the chain backward" query — finding prior
-- occurrences of a recurring reminder. Partial on non-null since the
-- vast majority of notes won't have a recurrence parent.
create index if not exists notes_recurred_from_id_idx
    on public.notes (recurred_from_id)
    where recurred_from_id is not null and deleted_at is null;


-- -----------------------------------------------------------------------------
-- 4. New system note types
-- -----------------------------------------------------------------------------
-- color_hex mirrors the iOS `Color.DS.appointment` / `Color.DS.milestone`
-- light values (the dark-mode hexes resolve client-side via the dynamic
-- color tokens; the DB stores a single hex for non-iOS clients). Same
-- pattern as the prior `add_pets_note_type.sql` / `add_book_note_type.sql`
-- migrations.
--
-- Slugs match `NoteType.rawValue` so `NotesRepository`'s slug→id cache
-- resolves them with no app-side changes besides the new enum cases.
-- A unit test (`NoteTypeTests.appointmentSlugResolvesToCase` /
-- `milestoneSlugResolvesToCase`) guards the slug contract.

insert into public.note_types (slug, display_name, color_hex, icon, structured_data_schema)
values
    ('appointment', 'Appointment', '#4A8085', 'calendar.badge.clock', '{"fields": []}'::jsonb),
    ('milestone',   'Milestone',   '#B85C7C', 'sparkles',             '{"fields": []}'::jsonb)
on conflict do nothing;
