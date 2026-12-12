-- A goalie whose coach is out of games can't start a new game unless they have
-- games of their own. (Coach covers first; otherwise the goalie's own bought
-- games; otherwise the upload is refused.)
--  * goalie_can_start_game(goalie): true unless the goalie is on a coach's
--    covered roster (active, not "goalie_pays_own"), that coach can't cover
--    them right now, and the goalie has no games of their own.
--    Goalies who pay their own way (goalie_pays_own) and goalies with no coach
--    are unaffected.
--  * my_upload_gate(): the same answer for the upload page, so it can say so
--    BEFORE a big upload starts.
--  * coach_sponsor_game_video(): refuses a new game when the answer is no.

create or replace function public.goalie_can_start_game(p_goalie uuid)
returns boolean language plpgsql stable security definer set search_path = public as $$
declare acc public.goalie_access;
begin
  if not exists (
    select 1 from public.coach_goalie_assignments a
     where a.goalie_id = p_goalie and a.coach_id <> p_goalie
       and a.active and not coalesce(a.goalie_pays_own, false)
  ) then return true; end if;
  if public.coach_covering(p_goalie) is not null then return true; end if;
  select * into acc from public.goalie_access where user_id = p_goalie;
  if found and acc.plan = 'pay_per_game' and acc.status = 'active' and acc.game_credits > 0 then return true; end if;
  return false;
end;
$$;

create or replace function public.my_upload_gate()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid(); coached boolean; nm text; own integer;
begin
  if me is null then return null; end if;
  select exists (select 1 from public.coach_goalie_assignments a where a.goalie_id = me and a.coach_id <> me and a.active and not coalesce(a.goalie_pays_own, false)) into coached;
  select p.full_name into nm from public.coach_goalie_assignments a join public.profiles p on p.id = a.coach_id where a.goalie_id = me and a.coach_id <> me and a.active order by a.id limit 1;
  select case when plan = 'pay_per_game' and status = 'active' then game_credits end into own from public.goalie_access where user_id = me;
  return jsonb_build_object('coached', coached, 'coach_name', nm, 'own_games', coalesce(own, 0), 'allowed', public.goalie_can_start_game(me));
end;
$$;
revoke all on function public.my_upload_gate() from public, anon;
grant execute on function public.my_upload_gate() to authenticated;
revoke all on function public.goalie_can_start_game(uuid) from public, anon;

create or replace function public.coach_sponsor_game_video()
returns trigger language plpgsql security definer set search_path = public as $$
declare
  acc public.goalie_access; caller uuid := auth.uid(); is_part boolean := false; own_pays boolean := false;
  cov uuid; cov_counted boolean := false;
begin
  if tg_op = 'UPDATE' then
    if caller is not null and not public.is_admin() then new.paid_by_coach := old.paid_by_coach; end if;
    return new;
  end if;
  new.paid_by_coach := null;
  if caller is null or public.is_admin() then return new; end if;
  if new.parent_video_id is not null then
    select exists (
      select 1 from public.game_videos p
       where p.id = new.parent_video_id and p.user_id = new.user_id and p.parent_video_id is null
         and p.status is distinct from 'clip' and coalesce(p.review_status, 'received') = 'received'
    ) into is_part;
  end if;

  -- The goalie uploads their own new game and their coach covers it.
  if caller = new.user_id then
    if not is_part and new.game_id is null and new.requested_game is not null then
      cov := public.coach_covering(caller);
      if cov is not null then
        select * into acc from public.goalie_access where user_id = cov for update;
        cov_counted := found and acc.plan = 'pay_per_game' and acc.status = 'active';
        if cov_counted and acc.game_credits <= 0 then
          cov := null; -- ran out a moment ago: the goalie's own games apply
        end if;
        if cov is not null then
          if cov_counted then
            perform set_config('app.credit_reason', 'Goalie upload (coach covers)', true);
            perform set_config('app.credit_other', caller::text, true);
            update public.goalie_access set game_credits = game_credits - 1, updated_at = now() where user_id = cov;
          end if;
          new.paid_by_coach := cov;
        end if;
      end if;
      -- Nobody is paying: the coach is out of games and the goalie has none
      -- of their own. Stop the new game here (more film for a game already
      -- started is a "part" and still allowed).
      if cov is null and not public.goalie_can_start_game(caller) then
        raise exception 'Your coach is out of games and you have none of your own. Buy games to add this one.' using errcode = 'P0001';
      end if;
    end if;
    return new;
  end if;

  select exists (
    select 1 from public.coach_goalie_assignments a
     where a.coach_id = caller and a.goalie_id = new.user_id and a.active and a.goalie_pays_own
  ) into own_pays;
  if not is_part and not own_pays and new.user_id is distinct from caller
     and public.is_my_goalie(new.user_id) and new.game_id is null and new.requested_game is not null then
    select * into acc from public.goalie_access where user_id = caller for update;
    if found and acc.plan = 'pay_per_game' and acc.status = 'active' then
      if acc.game_credits <= 0 then
        raise exception 'You have no games left. Ask Matias for more games.' using errcode = 'P0001';
      end if;
      perform set_config('app.credit_reason', 'Coach upload for a goalie', true);
      perform set_config('app.credit_other', new.user_id::text, true);
      update public.goalie_access set game_credits = game_credits - 1, updated_at = now() where user_id = caller;
    end if;
    new.paid_by_coach := caller;
  end if;
  return new;
end;
$$;
