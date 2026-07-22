-- =============================================================================
-- Migration 007: exercise tracking
-- =============================================================================
-- Structured exercise logging inside workout notes (Beyond-MVP block,
-- wireframe Screens 3a/3b/5).
--
-- Architecture: **sets live in the workout note's `structured_data`**, not a
-- separate `workout_logs` table. Same call as Reminders v1 ("a reminder is a
-- note"): the workout IS a timeline note — free-text body + photos + tags all
-- keep working, and there's no second entity to sync/soft-delete/share. The
-- old product-spec line that named a `workout_logs` table predates the hybrid
-- notes schema; `structured_data jsonb` was designed for exactly this shape
-- (see migration 001's header comment: "workout exercises with sets").
--
-- Three pieces:
--   1. `exercises` — the user's personal exercise catalog (name + muscle
--      groups). Auto-built from logging; powers picker search, muscle-group
--      tabs, and progression-chart identity ("Squat over 6 months") that
--      survives display-name edits.
--   2. `workout_sets` view — flattens workout-note `structured_data` into
--      one row per set, so chart queries filter/sort in Postgres instead of
--      shipping every workout note to the client. `security_invoker` means
--      the querying user's RLS on `notes` applies — no data leak, no
--      duplicate policies.
--   3. Populated `structured_data_schema` for the system `workout` type
--      (was `{"fields": []}` since migration 001).
--
-- `structured_data` shape for a workout note (snake_case keys, matching the
-- recipe/book schema precedent; `kind` discriminator per schema vocab):
--
--   {
--     "kind": "workout",
--     "entries": [
--       {
--         "id": "<uuid>",              -- client identity for SwiftUI lists
--         "exercise_id": "<uuid>",     -- FK-ish link to exercises.id (soft;
--                                      --   no DB constraint inside jsonb)
--         "name": "Back Squat",        -- denormalized for rendering even if
--                                      --   the catalog row is later deleted
--         "note": "felt strong",       -- optional per-exercise note
--         "sets": [
--           {"id": "<uuid>", "reps": 5, "weight_kg": 102.5},
--           {"id": "<uuid>", "duration_s": 1800, "distance_m": 5000}
--         ]
--       }
--     ]
--   }
--
-- Weight is stored canonically in **kg** (HealthKit-style); the client
-- converts for display per the user's unit preference. A set is either
-- strength-shaped (reps/weight_kg) or cardio-shaped (duration_s/distance_m);
-- all four fields optional so bodyweight sets ({"reps": 12}) work.
--
-- Re-runnable: `if not exists` / `drop policy if exists` / `create or
-- replace view` throughout.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- exercises — personal catalog
-- -----------------------------------------------------------------------------

create table if not exists public.exercises (
    id            uuid        primary key default gen_random_uuid(),
    user_id       uuid        not null references auth.users(id) on delete cascade,
    name          text        not null check (char_length(btrim(name)) between 1 and 80),
    -- Free-form in the DB (future custom groups); the iOS picker presents the
    -- fixed vocabulary: chest / back / legs / shoulders / arms / core /
    -- cardio / flexibility / other.
    muscle_groups text[]      not null default '{}',
    created_at    timestamptz not null default now(),
    updated_at    timestamptz not null default now(),
    -- Soft delete, same 30-day-retention convention as notes. A deleted
    -- catalog row does NOT touch past workout notes — they render from the
    -- denormalized `name` in structured_data.
    deleted_at    timestamptz
);

-- One live catalog entry per (user, case-insensitive name). "squat" and
-- "Squat" are the same exercise; the picker's create-new path checks this
-- before inserting, and the index backstops races.
create unique index if not exists exercises_user_name_uniq
    on public.exercises (user_id, lower(btrim(name)))
    where deleted_at is null;

-- Picker list query: user's live exercises, alphabetical.
create index if not exists exercises_user_live_idx
    on public.exercises (user_id, lower(name))
    where deleted_at is null;

grant select, insert, update, delete on public.exercises to authenticated;

alter table public.exercises enable row level security;

drop policy if exists "exercises_select_owner" on public.exercises;
create policy "exercises_select_owner"
    on public.exercises for select
    using (auth.uid() = user_id);

drop policy if exists "exercises_insert_owner" on public.exercises;
create policy "exercises_insert_owner"
    on public.exercises for insert
    with check (auth.uid() = user_id);

drop policy if exists "exercises_update_owner" on public.exercises;
create policy "exercises_update_owner"
    on public.exercises for update
    using (auth.uid() = user_id)
    with check (auth.uid() = user_id);

drop policy if exists "exercises_delete_owner" on public.exercises;
create policy "exercises_delete_owner"
    on public.exercises for delete
    using (auth.uid() = user_id);

drop trigger if exists exercises_set_updated_at on public.exercises;
create trigger exercises_set_updated_at
    before update on public.exercises
    for each row execute function public.set_updated_at();


-- -----------------------------------------------------------------------------
-- workout_sets — flat view for progression charts
-- -----------------------------------------------------------------------------
-- One row per logged set. Chart queries hit this with
--   ?exercise_id=eq.X&order=occurred_at  (PostgREST)
-- so the client never downloads unrelated notes. `security_invoker = true`
-- (Postgres 15+) makes the view run with the caller's privileges — the
-- `notes` RLS policies apply as if the user queried the table directly.

create or replace view public.workout_sets
with (security_invoker = true) as
select
    n.id                                          as note_id,
    n.user_id                                     as user_id,
    n.occurred_at                                 as occurred_at,
    (entry.value ->> 'exercise_id')::uuid         as exercise_id,
    entry.value ->> 'name'                        as exercise_name,
    (entry.ordinality)::int                       as entry_index,
    (s.ordinality)::int                           as set_index,
    (s.value ->> 'reps')::int                     as reps,
    (s.value ->> 'weight_kg')::double precision   as weight_kg,
    (s.value ->> 'duration_s')::int               as duration_s,
    (s.value ->> 'distance_m')::double precision  as distance_m
from public.notes n
cross join lateral jsonb_array_elements(coalesce(n.structured_data -> 'entries', '[]'::jsonb))
    with ordinality as entry(value, ordinality)
cross join lateral jsonb_array_elements(coalesce(entry.value -> 'sets', '[]'::jsonb))
    with ordinality as s(value, ordinality)
where n.deleted_at is null
  and n.structured_data ->> 'kind' = 'workout';

grant select on public.workout_sets to authenticated;

-- Planner support for the view's scan: partial index over workout-shaped
-- notes. Predicate matches the view's WHERE clause verbatim so it's usable.
create index if not exists notes_workout_sd_idx
    on public.notes (user_id, occurred_at)
    where deleted_at is null
      and structured_data ->> 'kind' = 'workout';


-- -----------------------------------------------------------------------------
-- workout note type — populate structured_data_schema
-- -----------------------------------------------------------------------------
-- Was '{"fields": []}' since migration 001. Recursive shape per the schema's
-- design comment ("arbitrarily complex shapes compose"). Documentation for
-- the future admin panel / renderer — iOS ships a native editor for this
-- shape and doesn't parse the schema at runtime.

update public.note_types
set structured_data_schema = '{
    "fields": [
        {"key": "entries", "type": "array", "required": false, "item": {
            "fields": [
                {"key": "id",          "type": "uuid",     "required": false},
                {"key": "exercise_id", "type": "uuid",     "required": false},
                {"key": "name",        "type": "string",   "required": true},
                {"key": "note",        "type": "string",   "required": false},
                {"key": "sets", "type": "array", "required": false, "item": {
                    "fields": [
                        {"key": "id",         "type": "uuid",   "required": false},
                        {"key": "reps",       "type": "int",    "required": false},
                        {"key": "weight_kg",  "type": "double", "required": false},
                        {"key": "duration_s", "type": "int",    "required": false},
                        {"key": "distance_m", "type": "double", "required": false}
                    ]
                }}
            ]
        }}
    ]
}'::jsonb
where slug = 'workout' and created_by_user_id is null;
