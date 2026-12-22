-- Monthly plans (Starter 3, Pro 6, Elite 10): each paid Stripe invoice tops the
-- goalie's game balance up to the plan's monthly allowance. Unused plan games do
-- not stack from month to month; extra games bought on top are kept as long as
-- the balance is higher. Idempotent per invoice, so a replayed webhook never
-- grants twice. Only the server (service role) can call it.
create or replace function public.grant_subscription_credits(
  p_user uuid, p_credits integer, p_invoice text, p_amount integer,
  p_currency text, p_customer text
) returns integer
language plpgsql security definer set search_path to 'public' as $$
declare inserted int; new_balance int;
begin
  if p_credits is null or p_credits <= 0 then raise exception 'Invalid credit amount'; end if;
  insert into public.game_credit_purchases (stripe_session_id, user_id, credits, amount_total, currency)
  values (p_invoice, p_user, p_credits, p_amount, p_currency)
  on conflict (stripe_session_id) do nothing;
  get diagnostics inserted = row_count;
  if inserted = 0 then
    select game_credits into new_balance from public.goalie_access where user_id = p_user;
    return coalesce(new_balance, 0);
  end if;
  perform set_config('app.credit_reason', 'Monthly plan games', true);
  insert into public.goalie_access (user_id, status, plan, access_until, game_credits, stripe_customer_id, note, paid)
  values (p_user, 'active', 'pay_per_game', null, p_credits, p_customer, 'Monthly plan', true)
  on conflict (user_id) do update set
    status = case when goalie_access.status = 'comp' then 'comp' else 'active' end,
    plan = case when goalie_access.status = 'comp' then goalie_access.plan else 'pay_per_game' end,
    access_until = case when goalie_access.status = 'comp' then goalie_access.access_until else null end,
    game_credits = greatest(goalie_access.game_credits, excluded.game_credits),
    stripe_customer_id = coalesce(excluded.stripe_customer_id, goalie_access.stripe_customer_id),
    paid = true, updated_at = now()
  returning game_credits into new_balance;
  return new_balance;
end;
$$;
revoke all on function public.grant_subscription_credits(uuid, integer, text, integer, text, text) from public, anon, authenticated;
grant execute on function public.grant_subscription_credits(uuid, integer, text, integer, text, text) to service_role;
