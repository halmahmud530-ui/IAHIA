-- =====================================================================
-- 0002_finance_tables.sql : obligations, payments, allocations, receipts, ledger
-- Money is always numeric(14,2). Never floating point.
-- =====================================================================

-- ---------- obligations (dues) ------------------------------------------
create table public.obligations (
  id           uuid primary key default gen_random_uuid(),
  member_id    uuid not null references public.members(id),
  kind         public.obligation_kind not null,
  period_date  date not null check (extract(day from period_date) = 1),
  due_date     date not null,
  amount       numeric(14,2) not null check (amount > 0),
  created_at   timestamptz not null default now(),
  constraint obligations_unique unique (member_id, kind, period_date)  -- no duplicate dues
);
create index obligations_member_period_idx on public.obligations (member_id, period_date);

-- waivers / corrections to an obligation (never edit the original amount)
create table public.obligation_adjustments (
  id             uuid primary key default gen_random_uuid(),
  obligation_id  uuid not null references public.obligations(id),
  member_id      uuid not null references public.members(id),
  amount         numeric(14,2) not null check (amount <> 0),
  reason         text not null check (length(trim(reason)) > 0),
  recorded_by    uuid references auth.users(id),
  created_at     timestamptz not null default now()
);
create index obligation_adjustments_ob_idx on public.obligation_adjustments (obligation_id);

-- ---------- ledger (double entry, append-only) ---------------------------
create table public.ledger_transactions (
  id               uuid primary key default gen_random_uuid(),
  txn_type         text not null,
  source_type      text,
  source_id        uuid,
  reference        text,
  memo             text,
  posted_on        date not null,
  created_by       uuid references auth.users(id),
  created_at       timestamptz not null default now(),
  reverses_txn_id  uuid references public.ledger_transactions(id),
  idempotency_key  text unique
);
create unique index ledger_transactions_one_reversal
  on public.ledger_transactions (reverses_txn_id) where reverses_txn_id is not null;
create index ledger_transactions_source_idx on public.ledger_transactions (source_type, source_id);

create table public.ledger_entries (
  id          bigint generated always as identity primary key,
  txn_id      uuid not null references public.ledger_transactions(id),
  account     public.ledger_account not null,
  member_id   uuid references public.members(id),
  project_id  uuid,  -- FK added in 0003
  debit       numeric(14,2) not null default 0 check (debit >= 0),
  credit      numeric(14,2) not null default 0 check (credit >= 0),
  check ((debit = 0) <> (credit = 0)),
  check (
    (account in ('MEMBER_CAPITAL','MEMBER_RESERVED','MEMBER_INVESTED','MEMBER_PROFIT') and member_id is not null)
    or (account in ('BANK','ANNUAL_FEE_FUND') and member_id is null and project_id is null)
    or (account in ('INVESTMENT_ASSET','PROJECT_INCOME','PROJECT_EXPENSE') and member_id is null and project_id is not null)
  )
);
create index ledger_entries_member_idx  on public.ledger_entries (member_id, account);
create index ledger_entries_project_idx on public.ledger_entries (project_id, account);
create index ledger_entries_txn_idx     on public.ledger_entries (txn_id);

-- ---------- payments -----------------------------------------------------
create table public.payments (
  id               uuid primary key default gen_random_uuid(),
  member_id        uuid not null references public.members(id),
  category         public.payment_category not null,
  method           public.payment_method not null,
  amount           numeric(14,2) not null check (amount > 0),
  paid_on          date not null,
  reference        text,
  proof_path       text,
  note             text,
  is_opening       boolean not null default false,
  idempotency_key  text not null unique,
  status           public.payment_status not null default 'posted',
  ledger_txn_id    uuid references public.ledger_transactions(id),
  recorded_by      uuid references auth.users(id),
  created_at       timestamptz not null default now(),
  reversed_at      timestamptz,
  reversed_by      uuid references auth.users(id),
  reversal_reason  text,
  check ((status = 'reversed') = (reversed_at is not null))
);
create index payments_member_idx on public.payments (member_id, paid_on);

create table public.payment_allocations (
  id             uuid primary key default gen_random_uuid(),
  payment_id     uuid not null references public.payments(id),
  obligation_id  uuid not null references public.obligations(id),
  member_id      uuid not null references public.members(id),
  amount         numeric(14,2) not null check (amount > 0),
  allocated_at   timestamptz not null default now(),
  reversed_at    timestamptz
);
create unique index payment_allocations_active_uq
  on public.payment_allocations (payment_id, obligation_id) where reversed_at is null;
create index payment_allocations_ob_idx  on public.payment_allocations (obligation_id) where reversed_at is null;
create index payment_allocations_pay_idx on public.payment_allocations (payment_id)    where reversed_at is null;

-- ---------- receipts -----------------------------------------------------
create sequence public.receipt_no_seq start 1;

create table public.receipts (
  id          uuid primary key default gen_random_uuid(),
  receipt_no  text not null unique
              default ('IAHIA-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.receipt_no_seq')::text, 6, '0')),
  payment_id  uuid not null unique references public.payments(id),
  member_id   uuid not null references public.members(id),
  issued_by   uuid references auth.users(id),
  issued_at   timestamptz not null default now(),
  snapshot    jsonb not null,   -- frozen copy of what the receipt showed
  voided_at   timestamptz
);

-- ---------- per-obligation balance view (used by RLS-aware clients) ------
create view public.obligation_balances with (security_invoker = true) as
select
  o.id                                                      as obligation_id,
  o.member_id,
  o.kind,
  o.period_date,
  o.due_date,
  o.amount,
  coalesce(adj.total, 0)                                    as adjustments,
  o.amount + coalesce(adj.total, 0)                         as effective_amount,
  coalesce(al.total, 0)                                     as allocated,
  o.amount + coalesce(adj.total, 0) - coalesce(al.total, 0) as outstanding
from public.obligations o
left join lateral (
  select sum(a.amount) as total from public.obligation_adjustments a where a.obligation_id = o.id
) adj on true
left join lateral (
  select sum(pa.amount) as total from public.payment_allocations pa
  where pa.obligation_id = o.id and pa.reversed_at is null
) al on true;
