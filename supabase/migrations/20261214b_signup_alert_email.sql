-- Email the company inbox whenever someone signs up. When a profile row is
-- created, this pings /api/admin/signup-alert (pg_net, asynchronous, after
-- the signup commits). That endpoint claims profiles whose signup_alerted_at
-- is empty and emails one alert each. Nothing here can block or fail a signup.
create extension if not exists pg_net with schema extensions;

alter table public.profiles add column if not exists signup_alerted_at timestamptz;
-- Everyone who already exists counts as announced.
update public.profiles set signup_alerted_at = now() where signup_alerted_at is null;

create or replace function public.notify_new_signup()
returns trigger language plpgsql security definer set search_path = public, extensions as $$
begin
  begin
    perform net.http_post(
      url := 'https://www.goalieiqanalytics.com/api/admin/signup-alert',
      headers := '{"Content-Type": "application/json"}'::jsonb,
      body := '{}'::jsonb,
      timeout_milliseconds := 8000
    );
  exception when others then
    -- never let an alert problem stop an account from being created
    null;
  end;
  return new;
end;
$$;

drop trigger if exists notify_new_signup on public.profiles;
create trigger notify_new_signup
  after insert on public.profiles
  for each row execute function public.notify_new_signup();
