-- ============================================================
-- Let the server save film links, and signed-in users read their own
-- ============================================================
-- This project doesn't grant new tables automatically, and 20261225_film_links.sql
-- didn't add the grants, so links were emailed but not saved or listed.
-- The row-level security policy still limits people to their own rows. Safe to re-run.
grant select on public.film_links to authenticated;
grant all on public.film_links to service_role;
grant usage, select on sequence public.film_links_id_seq to service_role;

notify pgrst, 'reload schema';
