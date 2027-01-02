-- =============================================================================
-- Challenges, the days they were done, and vision boards.
-- =============================================================================
-- Each day travels separately, so changing one doesn't replace the others.
-- As with goals, the date is the user's calendar day and the two-part key
-- keeps someone from adding a day to another person's challenge.
--
-- Boards can stand alone or arrive before their challenge. Photos and videos
-- live in note-media. Only their references belong in these rows.
-- Only adds things. Nothing existing is changed. Re-runnable.

create table if not exists public.challenges (
    id         uuid        primary key default gen_random_uuid(),
    user_id    uuid        not null references auth.users(id) on delete cascade,
    state      jsonb       not null check (jsonb_typeof(state) = 'object' and octet_length(state::text) < 200000),
    created_at timestamptz not null default now(),
    updated_at timestamptz not null default now(),
    deleted_at timestamptz,
    unique (id, user_id)
);

create index if not exists challenges_user_id_idx on public.challenges (user_id, id);

create table if not exists public.challenge_days (
    challenge_id uuid        not null,
    user_id      uuid        not null references auth.users(id) on delete cascade,
    day          date        not null,
    state        jsonb       not null check (jsonb_typeof(state) = 'object' and octet_length(state::text) < 500000),
    updated_at   timestamptz not null default now(),
    primary key (challenge_id, day),
    foreign key (challenge_id, user_id) references public.challenges (id, user_id) on delete cascade
);

create index if not exists challenge_days_user_day_idx on public.challenge_days (user_id, day, challenge_id);

create table if not exists public.vision_boards (
    id           uuid        primary key default gen_random_uuid(),
    user_id      uuid        not null references auth.users(id) on delete cascade,
    challenge_id uuid,
    state        jsonb       not null check (jsonb_typeof(state) = 'object' and octet_length(state::text) < 2000000),
    created_at   timestamptz not null default now(),
    updated_at   timestamptz not null default now(),
    deleted_at   timestamptz
);

create index if not exists vision_boards_user_id_idx on public.vision_boards (user_id, id);

grant select, insert, update, delete on public.challenges     to authenticated;
grant select, insert, update, delete on public.challenge_days to authenticated;
grant select, insert, update, delete on public.vision_boards  to authenticated;

alter table public.challenges     enable row level security;
alter table public.challenge_days enable row level security;
alter table public.vision_boards  enable row level security;

drop policy if exists "challenges_owner" on public.challenges;
create policy "challenges_owner" on public.challenges
    for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "challenge_days_owner" on public.challenge_days;
create policy "challenge_days_owner" on public.challenge_days
    for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

drop policy if exists "vision_boards_owner" on public.vision_boards;
create policy "vision_boards_owner" on public.vision_boards
    for all to authenticated using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- A day write that races deletion must either finish before the marker
-- is saved (so cleanup sees it), or leave the deleted challenge alone.
create or replace function public.check_challenge_day_parent()
returns trigger language plpgsql set search_path = '' as $$
begin
    perform 1 from public.challenges
        where id = new.challenge_id and user_id = new.user_id and deleted_at is null
        for share;
    if not found then
        raise exception 'This challenge is no longer available.' using errcode = '23503';
    end if;
    return new;
end;
$$;

drop trigger if exists challenge_days_check_parent on public.challenge_days;
create trigger challenge_days_check_parent
    before insert or update on public.challenge_days
    for each row execute function public.check_challenge_day_parent();

drop trigger if exists challenges_set_updated_at on public.challenges;
create trigger challenges_set_updated_at
    before update on public.challenges
    for each row execute function public.set_updated_at();

drop trigger if exists challenge_days_set_updated_at on public.challenge_days;
create trigger challenge_days_set_updated_at
    before update on public.challenge_days
    for each row execute function public.set_updated_at();

drop trigger if exists vision_boards_set_updated_at on public.vision_boards;
create trigger vision_boards_set_updated_at
    before update on public.vision_boards
    for each row execute function public.set_updated_at();
