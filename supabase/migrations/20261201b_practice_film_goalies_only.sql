-- Practice film is a goalie feature: only accounts with role 'goalie' can add or change it.
drop policy if exists "Own practice videos" on public.practice_videos;
create policy "Own practice videos" on public.practice_videos
  for all
  using (user_id = auth.uid())
  with check (
    user_id = auth.uid()
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'goalie')
  );

drop policy if exists "Own practice notes" on public.practice_notes;
create policy "Own practice notes" on public.practice_notes
  for all using (user_id = auth.uid())
  with check (
    user_id = auth.uid()
    and exists (select 1 from public.profiles p where p.id = auth.uid() and p.role = 'goalie')
    and exists (select 1 from public.practice_videos v where v.id = practice_video_id and v.user_id = auth.uid())
  );
