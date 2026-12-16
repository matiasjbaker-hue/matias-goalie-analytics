-- One read-only query that pulls everything the shot model trains on.
-- Run it in Supabase -> SQL Editor, then Export -> Download CSV, and:
--   node ml/export-dataset.mjs --from-one "<the file>.csv" --out ml/data/export_new
-- The limit at the end is needed: without one the editor stops at 100 rows.
with film as (
  select v.* from public.game_videos v
  where exists (select 1 from public.video_shot_drafts d where d.game_video_id = v.id)
)
select tbl, row_data from (
  select 1 as n, 'Games' as tbl, jsonb_strip_nulls(jsonb_build_object(
    'id', g.id, 'user_id', g.user_id, 'date', g.date, 'team', g.team, 'opponent', g.opponent))::text as row_data
  from public."Games" g
  union all
  select 2, 'Shots', jsonb_strip_nulls(jsonb_build_object(
    'shot_id', s.shot_id, 'game_id', s.game_id, 'user_id', s.user_id, 'outcome', s.outcome, 'period', s.period,
    'strength', s.strength, 'location', s.location, 'loc_x', s.loc_x, 'loc_y', s.loc_y, 'shot_type', s.shot_type,
    'release_type', s.release_type, 'game_video_id', s.game_video_id,
    'clip_start_seconds', s.clip_start_seconds, 'clip_end_seconds', s.clip_end_seconds))::text
  from public."Shots" s
  union all
  select 3, 'game_videos', jsonb_strip_nulls(jsonb_build_object(
    'id', f.id, 'game_id', f.game_id, 'user_id', f.user_id, 'storage_path', f.storage_path,
    'review_status', f.review_status, 'approved_at', f.approved_at, 'duration_seconds', f.duration_seconds,
    'parent_video_id', f.parent_video_id, 'part_order', f.part_order, 'team_jersey_color', f.team_jersey_color,
    'period_marks', f.period_marks::jsonb - '_published' - '_puck' - '_tl_raw' - '_tl_last' - '_edit' - '_ml_shots'))::text
  from film f
  union all
  select 4, 'video_shot_drafts', jsonb_strip_nulls(jsonb_build_object(
    'id', d.id, 'game_video_id', d.game_video_id, 't_seconds', d.t_seconds, 'period', d.period, 'outcome', d.outcome,
    'strength', d.strength, 'location', d.location, 'shot_type', d.shot_type, 'source', d.source,
    'created_at', d.created_at))::text
  from public.video_shot_drafts d
) x
order by n
limit 100000;
