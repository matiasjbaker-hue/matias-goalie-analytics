-- Coaches (and admins) can edit their goalies' game worksheets, e.g. to set goals.
-- The worksheet always belongs to the game's goalie (user_id).
drop policy if exists "Goalie writes own worksheet" on public.game_worksheets;
drop policy if exists "Goalie or coach writes worksheet" on public.game_worksheets;
create policy "Goalie or coach writes worksheet" on public.game_worksheets
  for all
  using (user_id = auth.uid() or public.is_admin() or public.is_my_goalie(user_id))
  with check (
    (user_id = auth.uid() or public.is_admin() or public.is_my_goalie(user_id))
    and exists (select 1 from public."Games" g where g.id = game_worksheets.game_id and g.user_id = game_worksheets.user_id)
  );
