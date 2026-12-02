-- =====================================================================
-- 0003_investment_tables.sql : independent investment projects
-- =====================================================================

create sequence public.project_no_seq start 1;

create table public.investment_projects (
  id                            uuid primary key default gen_random_uuid(),
  project_no                    text not null unique
                                default ('INV-' || lpad(nextval('public.project_no_seq')::text, 4, '0')),
  name                          text not null check (length(trim(name)) > 0),
  category                      text not null check (length(trim(category)) > 0),  -- খাত (sector)
  description                   text,
  investment_date               date,
  required_capital              numeric(14,2) not null check (required_capital > 0),
  expected_months               integer check (expected_months > 0),
  actual_months                 integer check (actual_months >= 0),
  status                        public.project_status not null default 'planned',
  funding_state                 public.funding_state not null default 'draft',
  guarantor_note                text,
  -- real-world decision by President and General Secretary, recorded by Finance Secretary
  decided_by_president          boolean not null default false,
  decided_by_general_secretary  boolean not null default false,
  decision_on                   date,
  decision_note                 text,
  decision_recorded_by          uuid references auth.users(id),
  confirmed_at                  timestamptz,
  disbursed_on                  date,
  disbursed_at                  timestamptz,
  closed_at                     timestamptz,
  cancelled_reason              text,
  created_by                    uuid references auth.users(id),
  created_at                    timestamptz not null default now(),
  updated_at                    timestamptz not null default now()
);
create trigger investment_projects_touch before update on public.investment_projects
  for each row execute function private.touch_updated_at();

alter table public.ledger_entries
  add constraint ledger_entries_project_fk foreign key (project_id) references public.investment_projects(id);

create table public.investment_participants (
  id                   uuid primary key default gen_random_uuid(),
  project_id           uuid not null references public.investment_projects(id),
  member_id            uuid not null references public.members(id),
  share_amount         numeric(14,2) not null check (share_amount >= 0),
  rounding_adjustment  numeric(14,2) not null default 0,
  reserved_amount      numeric(14,2) not null default 0 check (reserved_amount >= 0),
  disbursed_amount     numeric(14,2) not null default 0 check (disbursed_amount >= 0),
  returned_principal   numeric(14,2) not null default 0 check (returned_principal >= 0),
  profit_allocated     numeric(14,2) not null default 0,
  loss_allocated       numeric(14,2) not null default 0 check (loss_allocated >= 0),
  created_at           timestamptz not null default now(),
  unique (project_id, member_id)
);
create index investment_participants_member_idx on public.investment_participants (member_id);

-- কাফিল / জামানতকারী: one or more members per project
create table public.investment_kafils (
  project_id  uuid not null references public.investment_projects(id),
  member_id   uuid not null references public.members(id),
  note        text,
  created_at  timestamptz not null default now(),
  primary key (project_id, member_id)
);

create table public.investment_transactions (
  id               uuid primary key default gen_random_uuid(),
  project_id       uuid not null references public.investment_projects(id),
  kind             text not null check (kind in ('income', 'expense')),
  amount           numeric(14,2) not null check (amount > 0),
  txn_date         date not null,
  description      text,
  proof_path       text,
  idempotency_key  text not null unique,
  status           text not null default 'posted' check (status in ('posted', 'reversed')),
  ledger_txn_id    uuid references public.ledger_transactions(id),
  recorded_by      uuid references auth.users(id),
  created_at       timestamptz not null default now(),
  reversal_reason  text
);
create index investment_transactions_project_idx on public.investment_transactions (project_id);

create table public.investment_returns (
  id               uuid primary key default gen_random_uuid(),
  project_id       uuid not null references public.investment_projects(id),
  kind             text not null check (kind in ('principal', 'profit_cash')),
  amount           numeric(14,2) not null check (amount > 0),
  returned_on      date not null,
  reference        text,
  idempotency_key  text not null unique,
  ledger_txn_id    uuid references public.ledger_transactions(id),
  recorded_by      uuid references auth.users(id),
  created_at       timestamptz not null default now()
);
create index investment_returns_project_idx on public.investment_returns (project_id);

create table public.investment_return_lines (
  return_id  uuid not null references public.investment_returns(id),
  member_id  uuid not null references public.members(id),
  amount     numeric(14,2) not null check (amount > 0),
  primary key (return_id, member_id)
);

create table public.profit_loss_distributions (
  id                 uuid primary key default gen_random_uuid(),
  project_id         uuid not null references public.investment_projects(id),
  total_income       numeric(14,2) not null,
  total_expenses     numeric(14,2) not null,
  net_result         numeric(14,2) not null,   -- positive = profit, negative = loss
  participant_count  integer not null check (participant_count > 0),
  equal_share        numeric(14,2) not null,   -- truncated equal share (before rounding remainder)
  distributed_on     date not null,
  status             text not null default 'confirmed' check (status in ('confirmed', 'reversed')),
  ledger_txn_id      uuid references public.ledger_transactions(id),
  idempotency_key    text not null unique,
  confirmed_by       uuid references auth.users(id),
  created_at         timestamptz not null default now(),
  reversal_reason    text
);
create unique index profit_loss_one_confirmed_per_project
  on public.profit_loss_distributions (project_id) where status = 'confirmed';

create table public.profit_loss_lines (
  distribution_id      uuid not null references public.profit_loss_distributions(id),
  member_id            uuid not null references public.members(id),
  amount               numeric(14,2) not null,        -- signed
  rounding_adjustment  numeric(14,2) not null default 0,
  primary key (distribution_id, member_id)
);
