-- Game Review Worksheet: the goalie's own written review of a game
-- (same four sections as the worksheet at the end of the PDF report).
create table if not exists public.game_worksheets (
  id bigint generated always as identity primary key,
  game_id bigint not null references public."Games"(id) on delete cascade,
  user_id uuid not null default auth.uid() references auth.users(id) on delete cascade,
  went_well text,
  focus text,
  actions jsonb not null default '[]'::jsonb,
  how_know text,
  updated_at timestamptz not null default now(),
  unique (game_id)
);

create index if not exists game_worksheets_user_idx on public.game_worksheets (user_id);

alter table public.game_worksheets enable row level security;

-- The goalie writes their own; their coaches and admins can read it.
drop policy if exists "Read worksheets" on public.game_worksheets;
create policy "Read worksheets" on public.game_worksheets
  for select using (user_id = auth.uid() or public.is_admin() or public.is_my_goalie(user_id));

drop policy if exists "Goalie writes own worksheet" on public.game_worksheets;
create policy "Goalie writes own worksheet" on public.game_worksheets
  for all using (user_id = auth.uid())
  with check (
    user_id = auth.uid()
    and exists (select 1 from public."Games" g where g.id = game_id and g.user_id = auth.uid())
  );

grant select, insert, update, delete on public.game_worksheets to authenticated;
