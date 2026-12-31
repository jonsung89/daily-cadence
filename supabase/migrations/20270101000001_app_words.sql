-- =============================================================================
-- Migration 009: app_words
-- =============================================================================
-- Wording the app can pick up without an update. The app has its own copy and
-- works without this table; a row here only replaces the lines it names.
--
--   key    which list, like 'goal-lines' (the app's Resources/goal-lines.json)
--   value  the lines to change, in the same shape as that file. Both parts
--          have to be there, empty when nothing changes:
--          {"lines": {"spring": "Got a goal for this spring?"}, "goals": {}}
--
-- Everyone signed in can read it. Nobody can write to it through the API: it's
-- edited from the Supabase dashboard.
--
-- Only adds things. Re-runnable.
-- =============================================================================

create table if not exists public.app_words (
    key        text        primary key,
    value      jsonb       not null check (jsonb_typeof(value) = 'object' and octet_length(value::text) < 50000),
    updated_at timestamptz not null default now()
);

alter table public.app_words enable row level security;

drop policy if exists app_words_read on public.app_words;
create policy app_words_read on public.app_words
    for select to authenticated using (true);

revoke all on public.app_words from anon, authenticated;
grant select on public.app_words to authenticated;
