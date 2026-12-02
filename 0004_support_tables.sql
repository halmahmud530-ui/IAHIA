-- =====================================================================
-- 0004_support_tables.sql : notices, notifications, documents, reports,
--                           audit log, sync records
-- =====================================================================

create table public.notices (
  id            uuid primary key default gen_random_uuid(),
  title         text not null check (length(trim(title)) > 0),
  body          text not null,
  category      text not null default 'announcement'
                check (category in ('announcement', 'meeting', 'deposit_reminder', 'investment_update', 'administrative')),
  is_published  boolean not null default false,
  pinned        boolean not null default false,
  published_at  timestamptz,
  created_by    uuid references auth.users(id) default auth.uid(),
  created_at    timestamptz not null default now(),
  updated_at    timestamptz not null default now()
);
create trigger notices_touch before update on public.notices
  for each row execute function private.touch_updated_at();

create table public.notifications (
  id          uuid primary key default gen_random_uuid(),
  user_id     uuid not null references auth.users(id) on delete cascade,
  kind        text not null,
  title       text not null,
  body        text,
  dedupe_key  text not null,
  created_at  timestamptz not null default now(),
  read_at     timestamptz,
  unique (user_id, dedupe_key)          -- prevents duplicate notifications
);
create index notifications_user_idx on public.notifications (user_id, created_at desc);

create table public.documents (
  id            uuid primary key default gen_random_uuid(),
  owner_type    text not null check (owner_type in ('member', 'payment', 'investment_project', 'investment_transaction')),
  owner_id      uuid not null,
  kind          text not null,
  storage_path  text not null,
  file_name     text,
  uploaded_by   uuid references auth.users(id),
  created_at    timestamptz not null default now()
);
create index documents_owner_idx on public.documents (owner_type, owner_id);

create table public.reports (
  id             uuid primary key default gen_random_uuid(),
  kind           text not null,
  period_start   date,
  period_end     date,
  audience       text not null default 'office' check (audience in ('all', 'office', 'member')),
  member_id      uuid references public.members(id),
  storage_path   text,
  generated_by   uuid references auth.users(id),
  created_at     timestamptz not null default now(),
  check (audience <> 'member' or member_id is not null)
);

create table public.audit_logs (
  id           bigint generated always as identity primary key,
  at           timestamptz not null default now(),
  user_id      uuid,
  user_role    text,
  action       text not null,
  record_type  text not null,
  record_id    text,
  old_value    jsonb,
  new_value    jsonb,
  session_ref  text
);
create index audit_logs_at_idx     on public.audit_logs (at desc);
create index audit_logs_record_idx on public.audit_logs (record_type, record_id);

-- offline queue bookkeeping: one row per (user, idempotency key)
create table public.sync_records (
  id               uuid primary key default gen_random_uuid(),
  user_id          uuid not null references auth.users(id) default auth.uid(),
  device_id        text,
  idempotency_key  text not null,
  op_type          text not null,
  status           text not null default 'pending' check (status in ('pending', 'applied', 'failed')),
  result           jsonb,
  created_at       timestamptz not null default now(),
  unique (user_id, idempotency_key)
);
