-- Coaches don't see "Send a link instead" on the Add Game page unless this is on.
alter table public.profiles add column if not exists can_send_film_link boolean not null default false;
update public.profiles set can_send_film_link = true where id = '5ea610f9-7c12-4213-ad5a-c7a9bdb0c465';
