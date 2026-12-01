-- ============================================================
-- Practice film: upload practice video and keep your own notes on it
-- ============================================================
-- Run once in Supabase (SQL Editor -> paste -> Run). Safe to re-run.
--
-- Separate from game film on purpose: practice film never costs a game,
-- never goes to the review queue and has no stats. It is private to the
-- person who uploaded it. Each note is a moment in the video (seconds),
-- a short title, the note text and an optional "pre-game" star.

create table if not exists public.practice_videos (
  id               bigint generated always as identity primary key,
  user_id          uuid not null default auth.uid() references auth.users(id) on delete cascade,
  title            text not null,
  session_date     date,
  storage_path     text not null,
  duration_seconds real,
  created_at       timestamptz not null default now()
);
create index if not exists practice_videos_user_idx on public.practice_videos (user_id, created_at desc);

create table if not exists public.practice_notes (
  id                bigint generated always as identity primary key,
  practice_video_id bigint not null references public.practice_videos(id) on delete cascade,
  user_id           uuid not null default auth.uid() references auth.users(id) on delete cascade,
  t_seconds         numeric not null check (t_seconds >= 0),
  title             text,
  note              text,
  starred           boolean not null default false,
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now()
);
create index if not exists practice_notes_video_idx on public.practice_notes (practice_video_id, t_seconds);
create index if not exists practice_notes_user_idx on public.practice_notes (user_id) where starred;

alter table public.practice_videos enable row level security;
alter table public.practice_notes  enable row level security;

drop policy if exists "Own practice videos" on public.practice_videos;
create policy "Own practice videos" on public.practice_videos
  for all using (user_id = auth.uid()) with check (user_id = auth.uid());

drop policy if exists "Own practice notes" on public.practice_notes;
create policy "Own practice notes" on public.practice_notes
  for all using (user_id = auth.uid())
  with check (
    user_id = auth.uid()
    and exists (select 1 from public.practice_videos v where v.id = practice_video_id and v.user_id = auth.uid())
  );

grant select, insert, update, delete on public.practice_videos to authenticated;
grant select, insert, update, delete on public.practice_notes  to authenticated;
