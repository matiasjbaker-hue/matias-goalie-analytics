-- ============================================================
-- Film links a goalie or coach sends are saved (not just emailed)
-- ============================================================
-- So they show under "Your uploads" and the game date can be fixed after
-- sending. Written only by the server (service key); people can read their
-- own rows. Safe to re-run.
create table if not exists public.film_links (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  url text not null,
  game_text text,
  opponent text,
  game_date date,
  jersey text,
  goalie_name text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);
create index if not exists film_links_user_idx on public.film_links (user_id, created_at desc);
alter table public.film_links enable row level security;
drop policy if exists film_links_select_own on public.film_links;
create policy film_links_select_own on public.film_links for select
  using (user_id = auth.uid() or coalesce(public.is_admin(), false));
