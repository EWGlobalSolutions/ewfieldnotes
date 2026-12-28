-- ============================================================================
-- 002: Protect tier from self-upgrade + Stripe customer tracking
-- Run in Supabase Dashboard -> SQL Editor -> New Query
-- ============================================================================

-- Track which Stripe customer belongs to a profile (for subscription events)
alter table public.profiles
  add column if not exists stripe_customer_id text;

-- Block regular users from changing their own tier or quote count.
-- Only the service_role key (used by the Stripe webhook Edge Function)
-- and direct SQL (postgres role) may change these columns.
create or replace function public.protect_profile_tier()
returns trigger as $$
begin
  if auth.role() is distinct from 'service_role'
     and current_user not in ('postgres', 'supabase_admin') then
    if new.tier is distinct from old.tier then
      raise exception 'tier can only be changed by billing';
    end if;
    if new.monthly_quote_count is distinct from old.monthly_quote_count then
      raise exception 'monthly_quote_count can only be changed by the server';
    end if;
    if new.stripe_customer_id is distinct from old.stripe_customer_id then
      raise exception 'stripe_customer_id can only be changed by billing';
    end if;
  end if;
  return new;
end;
$$ language plpgsql security definer;

drop trigger if exists protect_profile_tier_trigger on public.profiles;
create trigger protect_profile_tier_trigger
  before update on public.profiles
  for each row execute function public.protect_profile_tier();
