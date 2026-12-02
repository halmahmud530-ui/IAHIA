-- =====================================================================
-- IAHIA — ইমাম আবু হানিফা (রহ.) ইনভেস্টমেন্ট অ্যাসোসিয়েশন
-- 0001_core.sql : enums, identity, members, applications, financial rules
-- =====================================================================

create schema if not exists private;

-- ---------- enums ----------------------------------------------------
create type public.app_office as enum ('president', 'general_secretary', 'finance_secretary');
create type public.member_status as enum ('pending', 'active', 'rejected', 'inactive', 'suspended');
create type public.application_status as enum ('submitted', 'approved', 'rejected', 'activated');
create type public.obligation_kind as enum ('monthly', 'additional', 'annual_charge');
create type public.payment_category as enum ('deposit', 'annual_charge');
create type public.payment_method as enum ('bkash', 'bank_transfer', 'bank_deposit', 'cash', 'other');
create type public.payment_status as enum ('posted', 'reversed');
create type public.project_status as enum ('planned', 'ongoing', 'completed', 'paused', 'loss', 'cancelled');
create type public.funding_state as enum ('draft', 'reserved', 'disbursed', 'released', 'closed');
create type public.ledger_account as enum (
  'BANK',               -- অ্যাসোসিয়েশনের ব্যাংক/নগদ (সম্পদ)
  'MEMBER_CAPITAL',     -- সদস্যের বিনিয়োগযোগ্য জমা (দায়)
  'MEMBER_RESERVED',    -- বিনিয়োগের জন্য সংরক্ষিত (দায়)
  'MEMBER_INVESTED',    -- বিনিয়োজিত মূলধন (দায়)
  'MEMBER_PROFIT',      -- সদস্যের মুনাফা হিসাব (দায়)
  'INVESTMENT_ASSET',   -- প্রকল্পে থাকা সম্পদ (সম্পদ)
  'PROJECT_INCOME',     -- প্রকল্পের আয়
  'PROJECT_EXPENSE',    -- প্রকল্পের ব্যয়
  'ANNUAL_FEE_FUND'     -- বার্ষিক খরচ ফি তহবিল (সদস্যের মূলধন নয়)
);

create or replace function private.touch_updated_at() returns trigger
language plpgsql as $$
begin
  new.updated_at := now();
  return new;
end $$;

create sequence public.member_no_seq start 1;
create sequence public.application_no_seq start 1;

-- ---------- office bearers (roles) ------------------------------------
-- Role is NEVER taken from the client. It is resolved from this table only.
create table public.office_bearers (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users(id) on delete restrict,
  office      public.app_office not null,
  term_start  date not null,
  term_end    date,
  is_active   boolean not null default true,
  created_at  timestamptz not null default now(),
  check (term_end is null or term_end >= term_start)
);
create unique index office_bearers_one_active_per_office on public.office_bearers (office) where is_active;
create unique index office_bearers_one_active_per_user   on public.office_bearers (user_id) where is_active;

-- ---------- members ---------------------------------------------------
create table public.members (
  id                uuid primary key default gen_random_uuid(),
  member_no         text unique check (member_no ~ '^[A-Za-z0-9-]{3,30}$'),
  user_id           uuid unique references auth.users(id) on delete restrict,
  status            public.member_status not null default 'pending',
  name_bn           text not null check (length(trim(name_bn)) > 0),
  name_en           text not null check (length(trim(name_en)) > 0),
  joined_on         date,
  photo_path        text,
  -- first month for which dues are charged (always the 1st of a month)
  obligation_start  date check (obligation_start is null or extract(day from obligation_start) = 1),
  created_at        timestamptz not null default now(),
  updated_at        timestamptz not null default now(),
  check (status <> 'active' or (member_no is not null and joined_on is not null))
);
create trigger members_touch before update on public.members
  for each row execute function private.touch_updated_at();

-- sensitive personal data lives in its own table with tighter RLS
create table public.member_private (
  member_id          uuid primary key references public.members(id),
  guardian_name      text,
  date_of_birth      date,
  mobile             text check (mobile is null or mobile ~ '^(\+?88)?01[3-9][0-9]{8}$'),
  present_address    text,
  permanent_address  text,
  occupation         text,
  nid_no             text,
  nominee            jsonb,
  emergency_contact  jsonb,
  updated_at         timestamptz not null default now()
);
create unique index member_private_mobile_uq on public.member_private (mobile) where mobile is not null;
create unique index member_private_nid_uq    on public.member_private (nid_no) where nid_no is not null;
create trigger member_private_touch before update on public.member_private
  for each row execute function private.touch_updated_at();

-- ---------- membership applications ------------------------------------
create table public.membership_applications (
  id                    uuid primary key default gen_random_uuid(),
  application_no        text not null unique
                        default ('APP-' || lpad(nextval('public.application_no_seq')::text, 4, '0')),
  member_id             uuid not null unique references public.members(id),
  status                public.application_status not null default 'submitted',
  submitted_at          timestamptz not null default now(),
  decision_by_office    text check (decision_by_office in ('president')),
  decision_on           date,
  decision_note         text,
  decision_recorded_by  uuid references auth.users(id),
  decision_recorded_at  timestamptz,
  verified_by           uuid references auth.users(id),
  activated_at          timestamptz
);

-- login identifiers (application_no and member_no -> auth user).
-- PRIVATE: never readable by clients; used only by the login Edge Function.
create table private.login_identifiers (
  identifier  text primary key,
  user_id     uuid not null references auth.users(id) on delete cascade,
  kind        text not null check (kind in ('application', 'member')),
  created_at  timestamptz not null default now()
);

-- ---------- configurable financial rules --------------------------------
create table public.financial_rules (
  key             text not null,
  effective_from  date not null,
  value           jsonb not null,
  note            text,
  created_by      uuid references auth.users(id),
  created_at      timestamptz not null default now(),
  primary key (key, effective_from)
);

create table public.app_settings (
  key         text primary key,
  value       jsonb not null,
  updated_by  uuid references auth.users(id),
  updated_at  timestamptz not null default now()
);
