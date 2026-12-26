-- Public scout profile: one row per goalie who turns it on.
create table if not exists public.scout_profiles (
  user_id uuid primary key references auth.users(id) on delete cascade,
  slug text unique not null,
  enabled boolean not null default false,
  show_birth_year boolean not null default false,
  show_physical boolean not null default true,
  show_games boolean not null default true,
  bio text,
  contact_email text,
  updated_at timestamptz not null default now()
);
alter table public.scout_profiles enable row level security;
drop policy if exists "scout_profiles owner read" on public.scout_profiles;
create policy "scout_profiles owner read" on public.scout_profiles for select using (auth.uid() = user_id);
-- Writes and the public page go through /api/scout with the service key.
