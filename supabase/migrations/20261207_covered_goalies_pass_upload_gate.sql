-- A goalie whose coach covers their games can upload (the RLS paywall policy
-- already says so, see 20261115), but the upload API asks my_has_access() and
-- that only looked at the goalie's own access row. Covered goalies with no row
-- got "Your GoalieIQ access isn't active." on their first upload. Their free
-- game used to hide this; removing it for Shea's goalies exposed it.
create or replace function public.my_has_access()
returns boolean
language sql
stable
security definer
set search_path = public
as $$
  select public.has_access(auth.uid())
      or public.coach_covering(auth.uid()) is not null;
$$;
