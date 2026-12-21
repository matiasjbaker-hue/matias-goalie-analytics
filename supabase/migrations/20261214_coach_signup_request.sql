-- Sign-up can now say "I'm a coach / trainer". That only FLAGS the account
-- (profiles.coach_requested); the role stays 'goalie' until an admin
-- approves it, so nobody can make themselves a coach.
alter table public.profiles add column if not exists coach_requested boolean not null default false;

create or replace function public.handle_new_user()
returns trigger language plpgsql security definer set search_path to 'public' as $$
declare
  by_txt text := new.raw_user_meta_data ->> 'birth_year';
  by_int int;
  wants_coach boolean := (new.raw_user_meta_data ->> 'account_type') = 'coach';
begin
  if by_txt ~ '^[0-9]{4}$' then
    by_int := by_txt::int;
    if by_int < 1950 or by_int > extract(year from now())::int then by_int := null; end if;
  end if;

  insert into public.profiles (id, full_name, role, heard_from, heard_from_other, team, birth_year, coach_requested)
  values (
    new.id,
    new.raw_user_meta_data ->> 'name',
    'goalie',
    nullif(left(new.raw_user_meta_data ->> 'heard_from', 80), ''),
    nullif(left(new.raw_user_meta_data ->> 'heard_from_other', 200), ''),
    nullif(left(btrim(new.raw_user_meta_data ->> 'team'), 80), ''),
    by_int,
    coalesce(wants_coach, false)
  )
  on conflict (id) do nothing;

  return new;
end;
$$;
