-- Coaches who keep control of their own games (Taylor Welsh): their goalies
-- can't start a new game against the coach's balance. The coach uploads for
-- them (that still comes out of the coach's games, the coach's call). A goalie
-- with games of their own can still use those.
--  * profiles.coach_uploads_only marks such a coach.
--  * coach_covering() skips them, so a goalie upload is never charged to them.
--  * my_upload_gate() reports coach_uploads so the upload page can say so.

alter table public.profiles add column if not exists coach_uploads_only boolean not null default false;
update public.profiles set coach_uploads_only = true where id = 'ffbb1282-ca81-4d48-81c6-739a6bd6d4c6';

create or replace function public.coach_covering(p_goalie uuid)
returns uuid language sql stable security definer set search_path = public as $$
  select a.coach_id
    from public.coach_goalie_assignments a
    join public.profiles p on p.id = a.coach_id
    left join public.goalie_access c on c.user_id = a.coach_id
   where a.goalie_id = p_goalie
     and a.active
     and not coalesce(a.goalie_pays_own, false)
     and not p.coach_uploads_only
     and (c.user_id is null
          or c.plan is distinct from 'pay_per_game'
          or c.status <> 'active'
          or c.game_credits > 0)
   order by a.id
   limit 1;
$$;

create or replace function public.my_upload_gate()
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare me uuid := auth.uid(); coached boolean; nm text; own integer; up_only boolean;
begin
  if me is null then return null; end if;
  select exists (select 1 from public.coach_goalie_assignments a where a.goalie_id = me and a.coach_id <> me and a.active and not coalesce(a.goalie_pays_own, false)) into coached;
  select p.full_name, p.coach_uploads_only into nm, up_only from public.coach_goalie_assignments a join public.profiles p on p.id = a.coach_id where a.goalie_id = me and a.coach_id <> me and a.active and not coalesce(a.goalie_pays_own, false) order by a.id limit 1;
  select case when plan = 'pay_per_game' and status = 'active' then game_credits end into own from public.goalie_access where user_id = me;
  return jsonb_build_object('coached', coached, 'coach_name', nm, 'own_games', coalesce(own, 0), 'allowed', public.goalie_can_start_game(me), 'coach_uploads', coalesce(up_only, false));
end;
$$;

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
        if exists (select 1 from public.coach_goalie_assignments a join public.profiles c on c.id = a.coach_id
                    where a.goalie_id = caller and a.active and not coalesce(a.goalie_pays_own, false) and c.coach_uploads_only) then
          raise exception 'Your coach uploads your games for you. Send your film to them.' using errcode = 'P0001';
        end if;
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
