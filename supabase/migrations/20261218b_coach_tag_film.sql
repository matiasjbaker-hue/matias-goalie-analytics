-- Brent (and any coach we switch it on for) can add shots straight onto a
-- goalie's game film with the S key; they go into the goalie's stats.
--  * profiles.can_tag_film turns the button and hotkey on for a coach.
--  * Coaches can already insert/update their goalies' Games and Shots; the
--    shot totals also live in "Period Stats", so they need that too.
--  * The three per-coach switches can only be changed by an admin (a coach
--    could otherwise switch their own off or on from the browser).

alter table public.profiles add column if not exists can_tag_film boolean not null default false;
update public.profiles set can_tag_film = true where id = '5ea610f9-7c12-4213-ad5a-c7a9bdb0c465';

drop policy if exists "Coaches can update their goalies' period stats" on public."Period Stats";
create policy "Coaches can update their goalies' period stats" on public."Period Stats"
  for update using (public.is_my_goalie(user_id)) with check (public.is_my_goalie(user_id));

drop policy if exists "Coaches can add period stats for their goalies" on public."Period Stats";
create policy "Coaches can add period stats for their goalies" on public."Period Stats"
  for insert with check (public.is_my_goalie(user_id));

create or replace function public.guard_coach_switches()
returns trigger language plpgsql security definer set search_path = public as $$
begin
  if auth.uid() is not null and not public.is_admin() then
    new.coach_uploads_only := old.coach_uploads_only;
    new.can_send_film_link := old.can_send_film_link;
    new.can_tag_film := old.can_tag_film;
  end if;
  return new;
end;
$$;
drop trigger if exists guard_coach_switches on public.profiles;
create trigger guard_coach_switches before update on public.profiles
  for each row execute function public.guard_coach_switches();
