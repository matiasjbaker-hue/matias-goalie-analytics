-- Screen-recorded film walkthroughs: a coach records themselves playing and
-- pausing a goalie's game film (screen + voice); the goalie watches it on the
-- game page. The video file lives in R2 under the goalie's folder.
create table if not exists public.game_walkthroughs (
  id bigint generated always as identity primary key,
  game_id bigint not null references public."Games"(id) on delete cascade,
  goalie_id uuid not null references auth.users(id) on delete cascade,
  author_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  author_name text,
  title text,
  storage_path text not null,
  duration_seconds integer,
  created_at timestamptz not null default now()
);

create index if not exists game_walkthroughs_game_idx on public.game_walkthroughs (game_id);

alter table public.game_walkthroughs enable row level security;

drop policy if exists "Read walkthroughs" on public.game_walkthroughs;
create policy "Read walkthroughs" on public.game_walkthroughs
  for select using (goalie_id = auth.uid() or author_id = auth.uid() or public.is_admin() or public.is_my_goalie(goalie_id));

drop policy if exists "Coaches add walkthroughs" on public.game_walkthroughs;
create policy "Coaches add walkthroughs" on public.game_walkthroughs
  for insert with check (
    author_id = auth.uid()
    and (public.is_admin() or public.is_my_goalie(goalie_id))
    and exists (select 1 from public."Games" g where g.id = game_walkthroughs.game_id and g.user_id = game_walkthroughs.goalie_id)
  );

drop policy if exists "Authors delete walkthroughs" on public.game_walkthroughs;
create policy "Authors delete walkthroughs" on public.game_walkthroughs
  for delete using (author_id = auth.uid() or public.is_admin());

grant select, insert, delete on public.game_walkthroughs to authenticated;
