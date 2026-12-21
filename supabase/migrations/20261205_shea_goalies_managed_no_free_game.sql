-- Shea Spanier's goalies: hidden from the main Goalies list (coach_managed) and
-- no free first game, because their games come out of Shea's pay-per-game
-- account. Same idea as Taylor / Zac, but done at assignment time so it holds
-- for every goalie assigned to Shea from now on.

-- 1. Hide on assign (insert, or re-activation) for Shea as well.
create or replace function public.default_coach_managed()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if tg_op = 'UPDATE' and not (
       (new.active and not coalesce(old.active, false))
    or (not coalesce(new.goalie_pays_own, false) and coalesce(old.goalie_pays_own, false))
    or new.coach_id is distinct from old.coach_id
  ) then
    return new;
  end if;
  if new.active
     and not coalesce(new.goalie_pays_own, false)
     and exists (select 1 from public.profiles c where c.id = new.coach_id
                 and (c.full_name ilike 'Taylor%' or c.full_name = 'Zac Bierk'
                      or c.full_name ilike 'Shea Spanier%')) then
    new.coach_managed := true;
  end if;
  return new;
end;
$$;

drop trigger if exists default_coach_managed_upd on public.coach_goalie_assignments;
create trigger default_coach_managed_upd
  before update of active, goalie_pays_own, coach_id on public.coach_goalie_assignments
  for each row execute function public.default_coach_managed();

-- 2. Shea's goalies are blocked from the free first game (like Taylor's).
create or replace function public.free_game_blocked(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select exists (
    select 1 from public.coach_goalie_assignments a
    join public.profiles c on c.id = a.coach_id
    where a.goalie_id = p_user and a.active
      and (c.full_name ilike 'Taylor%' or c.full_name ilike 'Shea Spanier%')
  ) or exists (
    select 1 from public.profiles p
    where p.id = p_user
      and (coalesce(p.heard_from_other, '') ilike '%taylor%' or coalesce(p.heard_from, '') ilike '%taylor%')
  );
$$;
revoke all on function public.free_game_blocked(uuid) from public, anon;

-- 3. Discard an unused free game when a goalie becomes Shea's (or Taylor's).
--    Only the untouched "Free first game" row goes: never a paid balance, and
--    never once the goalie has already added a game.
create or replace function public.discard_unused_free_game(p_user uuid)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare acc public.goalie_access;
begin
  if not public.free_game_blocked(p_user) then return false; end if;
  select * into acc from public.goalie_access where user_id = p_user for update;
  if not found
     or acc.paid
     or acc.stripe_customer_id is not null
     or acc.stripe_subscription_id is not null
     or acc.granted_by is not null
     or acc.note is distinct from 'Free first game'
     or coalesce(acc.game_credits, 0) <= 0
     or exists (select 1 from public."Games" g where g.user_id = p_user) then
    return false;
  end if;
  perform set_config('app.credit_reason', 'Free game removed (coach covers games)', true);
  update public.goalie_access set game_credits = 0, updated_at = now() where user_id = p_user;
  delete from public.goalie_access where user_id = p_user;
  return true;
end;
$$;
revoke all on function public.discard_unused_free_game(uuid) from public, anon;

create or replace function public.assignment_discard_free_game()
returns trigger
language plpgsql
security definer
set search_path = public
as $$
begin
  if new.active then
    perform public.discard_unused_free_game(new.goalie_id);
  end if;
  return null;
end;
$$;

drop trigger if exists assignment_discard_free_game on public.coach_goalie_assignments;
create trigger assignment_discard_free_game
  after insert or update of active, coach_id on public.coach_goalie_assignments
  for each row execute function public.assignment_discard_free_game();

-- 4. Apply to Shea's goalies already assigned.
update public.coach_goalie_assignments a
   set coach_managed = true
  from public.profiles c
 where c.id = a.coach_id and c.full_name ilike 'Shea Spanier%'
   and a.active and not coalesce(a.goalie_pays_own, false) and not a.coach_managed;

select public.discard_unused_free_game(a.goalie_id)
  from public.coach_goalie_assignments a
  join public.profiles c on c.id = a.coach_id
 where c.full_name ilike 'Shea Spanier%' and a.active;
