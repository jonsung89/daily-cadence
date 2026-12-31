-- =============================================================================
-- Migration 008: goals
-- =============================================================================
-- Goals, the days they were done, and the island they grow.
--
--   1. `goals`            what the user wants to do, how often, what counts
--                         and when to be reminded.
--   2. `goal_completions` one row per goal per day it was done. A goal counts
--                         once a day, so (goal_id, day) is the primary key.
--                         The island grows from these rows too.
--   3. `goal_months`      view: how many days per goal per month, so the app
--                         can show a total without downloading every day.
--   4. `islands`          one row per person per year: its name, how their
--                         little person looks, and what they've built. Trees
--                         and flowers follow from the days in 2.
--
-- Choices:
--   - `day` is `date`, not `timestamptz`: the calendar day the user saw.
--   - (goal_id, user_id) is a composite foreign key. A plain key on goal_id
--     would let someone record a day on another person's goal, because foreign
--     keys don't go through RLS.
--   - `note_id` has no foreign key. A day can reach the server before its note
--     does (the app sends them separately), and deleted notes stay as rows.
--   - `preset`, `symbol`, `color` and `counts` are free text the app
--     understands, so new ones don't need a migration.
--   - An island is one `jsonb` value. Only the app reads it, always whole, and
--     nothing is ever looked up by what's inside. The size check keeps a
--     broken app from storing something huge.
--
-- Only adds things. Nothing existing is changed. Re-runnable.
-- =============================================================================

create table if not exists public.goals (
    id               uuid        primary key default gen_random_uuid(),
    user_id          uuid        not null references auth.users(id) on delete cascade,
    -- The ready-made goal it started from. NULL = the user wrote it.
    preset           text,
    -- The app allows 60 characters as people count them. One can take several
    -- here (emoji, Hindi, Thai).
    name             text        not null check (char_length(btrim(name)) between 1 and 480),
    symbol           text        not null,
    color            text        not null,
    times_per_week   smallint    not null check (times_per_week between 1 and 7),
    -- Set days, 1 = Sunday to 7 = Saturday. Empty = any days.
    weekdays         smallint[]  not null default '{}'
                                 check (weekdays <@ array[1,2,3,4,5,6,7]::smallint[]),
    -- Kinds of note that count without being asked. Empty = checked off by hand.
    counts           text[]      not null default '{}',
    -- Minutes after midnight, in the phone's time zone. NULL = no reminder.
    reminder_minutes smallint    check (reminder_minutes between 0 and 1439),
    plan             jsonb       check (jsonb_typeof(plan) = 'object' and octet_length(plan::text) < 20000),
    -- The first day it counts, for a goal set up ahead of time. NULL = from
    -- the day it was made.
    starts_on        date,
    created_at       timestamptz not null default now(),
    updated_at       timestamptz not null default now(),
    paused_at        timestamptz,
    deleted_at       timestamptz,
    unique (id, user_id)
);

create index if not exists goals_user_live_idx
    on public.goals (user_id, created_at)
    where deleted_at is null;

create table if not exists public.goal_completions (
    goal_id    uuid        not null,
    user_id    uuid        not null references auth.users(id) on delete cascade,
    day        date        not null,
    note_id    uuid,
    -- Checked off by the user, so it stays when the note goes.
    by_hand    boolean     not null default false,
    created_at timestamptz not null default now(),
    primary key (goal_id, day),
    foreign key (goal_id, user_id) references public.goals (id, user_id) on delete cascade
);

create index if not exists goal_completions_user_day_idx
    on public.goal_completions (user_id, day);

create table if not exists public.islands (
    user_id    uuid        not null references auth.users(id) on delete cascade,
    year       smallint    not null check (year between 2020 and 2200),
    state      jsonb       not null check (jsonb_typeof(state) = 'object' and octet_length(state::text) < 200000),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    primary key (user_id, year)
);

create or replace view public.goal_months
with (security_invoker = true) as
select
    user_id,
    goal_id,
    date_trunc('month', day)::date as month,
    count(*)::int                  as days_done
from public.goal_completions
group by user_id, goal_id, date_trunc('month', day)::date;

-- RLS gates rows, GRANT gates the table. See 20260427000003.
grant select, insert, update, delete on public.goals            to authenticated;
grant select, insert, update, delete on public.goal_completions to authenticated;
grant select, insert, update, delete on public.islands          to authenticated;
grant select                         on public.goal_months      to authenticated;

alter table public.goals            enable row level security;
alter table public.goal_completions enable row level security;
alter table public.islands          enable row level security;

drop policy if exists "goals_select_owner" on public.goals;
create policy "goals_select_owner" on public.goals
    for select using (auth.uid() = user_id);
drop policy if exists "goals_insert_owner" on public.goals;
create policy "goals_insert_owner" on public.goals
    for insert with check (auth.uid() = user_id);
drop policy if exists "goals_update_owner" on public.goals;
create policy "goals_update_owner" on public.goals
    for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "goals_delete_owner" on public.goals;
create policy "goals_delete_owner" on public.goals
    for delete using (auth.uid() = user_id);

drop policy if exists "goal_completions_select_owner" on public.goal_completions;
create policy "goal_completions_select_owner" on public.goal_completions
    for select using (auth.uid() = user_id);
drop policy if exists "goal_completions_insert_owner" on public.goal_completions;
create policy "goal_completions_insert_owner" on public.goal_completions
    for insert with check (auth.uid() = user_id);
drop policy if exists "goal_completions_update_owner" on public.goal_completions;
create policy "goal_completions_update_owner" on public.goal_completions
    for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "goal_completions_delete_owner" on public.goal_completions;
create policy "goal_completions_delete_owner" on public.goal_completions
    for delete using (auth.uid() = user_id);

drop policy if exists "islands_select_owner" on public.islands;
create policy "islands_select_owner" on public.islands
    for select using (auth.uid() = user_id);
drop policy if exists "islands_insert_owner" on public.islands;
create policy "islands_insert_owner" on public.islands
    for insert with check (auth.uid() = user_id);
drop policy if exists "islands_update_owner" on public.islands;
create policy "islands_update_owner" on public.islands
    for update using (auth.uid() = user_id) with check (auth.uid() = user_id);
drop policy if exists "islands_delete_owner" on public.islands;
create policy "islands_delete_owner" on public.islands
    for delete using (auth.uid() = user_id);

drop trigger if exists goals_set_updated_at on public.goals;
create trigger goals_set_updated_at
    before update on public.goals
    for each row execute function public.set_updated_at();

drop trigger if exists islands_set_updated_at on public.islands;
create trigger islands_set_updated_at
    before update on public.islands
    for each row execute function public.set_updated_at();
