-- A coach can also use GoalieIQ as a goalie (upload and review their own games).
-- Done as a self-assignment (coach_id = goalie_id = the coach) so every existing
-- coach flow, RLS policy and upload path works unchanged. The coach's own
-- games balance pays for their own games, like any goalie.
create or replace function public.coach_track_self(p_on boolean)
returns void language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid();
begin
  if me is null or not exists (select 1 from public.profiles where id = me and role in ('coach','admin')) then
    raise exception 'Only a coach account can do this.' using errcode = 'P0001';
  end if;
  insert into public.coach_goalie_assignments (coach_id, goalie_id, active, coach_managed, goalie_pays_own)
  values (me, me, coalesce(p_on, true), false, false)
  on conflict (coach_id, goalie_id) do update set active = coalesce(p_on, true);
end;
$$;
revoke all on function public.coach_track_self(boolean) from public, anon;
grant execute on function public.coach_track_self(boolean) to authenticated;

-- Carson Cronquist asked to test with his own game.
insert into public.coach_goalie_assignments (coach_id, goalie_id, active, coach_managed, goalie_pays_own)
values ('796b911a-d757-401b-8532-e5d749da1138','796b911a-d757-401b-8532-e5d749da1138', true, false, false)
on conflict (coach_id, goalie_id) do update set active = true;
