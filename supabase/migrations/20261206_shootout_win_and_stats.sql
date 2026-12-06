-- Shootout stats on a game: shots faced and saves in the shootout. Kept apart
-- from shots_against / saves so a shootout never changes SV% or GAA.
-- Result "SOW" (shootout win) is just a new value in the existing text column.
alter table public."Games"
  add column if not exists shootout_shots integer check (shootout_shots is null or shootout_shots >= 0),
  add column if not exists shootout_saves integer check (shootout_saves is null or shootout_saves >= 0);
alter table public."Games"
  drop constraint if exists games_shootout_saves_le_shots;
alter table public."Games"
  add constraint games_shootout_saves_le_shots
  check (shootout_saves is null or shootout_shots is null or shootout_saves <= shootout_shots);
