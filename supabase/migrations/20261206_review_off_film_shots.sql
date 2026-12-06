-- Shots the camera missed: counted in the game's totals but with no clip.
-- Added in Review before publishing; they publish as shots with no video
-- (the Shot Log shows "No clip") and no clip is made for them.
alter table public.video_shot_drafts
  add column if not exists off_film boolean not null default false;
