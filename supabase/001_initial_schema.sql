-- ============================================================================
-- Field Notes & Estimate Generator - Supabase Schema & Row-Level Security (RLS)
-- ============================================================================
-- Run this entire script inside your Supabase Dashboard -> SQL Editor -> New Query

-- Enable UUID extension
create extension if not exists "uuid-ossp";

-- 1. PROFILES TABLE (Business Branding & Tier Status)
create table public.profiles (
  id uuid references auth.users on delete cascade primary key,
  business_name text not null default 'My Trade Business',
  business_phone text,
  business_email text,
  business_address text,
  default_tax_rate numeric(5,4) default 0.0000,
  tier text not null default 'free' check (tier in ('free', 'pro', 'lifetime')),
  monthly_quote_count integer not null default 0,
  updated_at timestamptz not null default now()
);

alter table public.profiles enable row level security;

create policy "Users can view own profile"
  on public.profiles for select using (auth.uid() = id);

create policy "Users can update own profile"
  on public.profiles for update using (auth.uid() = id);

create policy "Users can insert own profile"
  on public.profiles for insert with check (auth.uid() = id);

-- Automatically create a profile row on user signup
create or replace function public.handle_new_user()
returns trigger as $$
begin
  insert into public.profiles (id, business_email)
  values (new.id, new.email);
  return new;
end;
$$ language plpgsql security definer;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute procedure public.handle_new_user();

-- 2. CLIENTS TABLE (Offline-First Syncable CRM)
create table public.clients (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid references auth.users on delete cascade not null,
  name text not null,
  phone text,
  email text,
  address text,
  notes text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz -- Soft delete for offline sync reconciliation
);

alter table public.clients enable row level security;

create policy "Users manage own clients"
  on public.clients for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- 3. ESTIMATES / INVOICES TABLE
create table public.estimates (
  id uuid primary key default uuid_generate_v4(),
  user_id uuid references auth.users on delete cascade not null,
  client_id uuid references public.clients on delete set null,
  client_name_snapshot text not null,
  doc_type text not null default 'quote' check (doc_type in ('quote', 'invoice')),
  status text not null default 'draft' check (status in ('draft', 'sent', 'accepted', 'paid', 'overdue')),
  raw_voice_transcript text,
  job_summary text,
  line_items jsonb not null default '[]'::jsonb,
  subtotal numeric(10,2) not null default 0.00,
  tax_amount numeric(10,2) not null default 0.00,
  total_amount numeric(10,2) not null default 0.00,
  follow_up_date date,
  follow_up_note text,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  deleted_at timestamptz
);

alter table public.estimates enable row level security;

create policy "Users manage own estimates"
  on public.estimates for all using (auth.uid() = user_id) with check (auth.uid() = user_id);

-- Indexes for fast delta-sync queries
create index idx_clients_user_updated on public.clients(user_id, updated_at);
create index idx_estimates_user_updated on public.estimates(user_id, updated_at);
