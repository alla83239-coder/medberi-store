-- МёдБери: складской контур в существующем Supabase.
-- Безопасная основа: отдельные таблицы, allowlist сотрудников, RLS,
-- неизменяемый журнал движений и атомарное проведение поступления.
-- Перед запуском: экспортируйте БД. После запуска добавьте владельца в warehouse_users
-- через SQL Editor (см. warehouse-supabase-SETUP.md). Пока владелец не добавлен,
-- доступ к складским данным закрыт для всех пользователей.

begin;

create table if not exists public.warehouse_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  role text not null default 'owner' check (role in ('owner','manager','viewer')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create or replace function public.warehouse_can_access()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.warehouse_users wu
    where wu.user_id = auth.uid() and wu.active = true
  );
$$;

create or replace function public.warehouse_can_manage()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists (
    select 1 from public.warehouse_users wu
    where wu.user_id = auth.uid()
      and wu.active = true
      and wu.role in ('owner','manager')
  );
$$;

revoke all on function public.warehouse_can_access() from public;
revoke all on function public.warehouse_can_manage() from public;
grant execute on function public.warehouse_can_access() to authenticated;
grant execute on function public.warehouse_can_manage() to authenticated;

create table if not exists public.warehouse_suppliers (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  contact_name text,
  phone text,
  email text,
  notes text,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now()
);

create unique index if not exists warehouse_suppliers_name_uq
  on public.warehouse_suppliers (lower(name));

create table if not exists public.warehouse_items (
  id uuid primary key default gen_random_uuid(),
  sku text unique,
  name text not null,
  category text not null default 'Товары',
  unit text not null,
  stock numeric(14,3) not null default 0 check (stock >= 0),
  min_stock numeric(14,3) not null default 0 check (min_stock >= 0),
  target_stock numeric(14,3),
  avg_cost numeric(14,4) not null default 0 check (avg_cost >= 0),
  last_cost numeric(14,4) not null default 0 check (last_cost >= 0),
  supplier_id uuid references public.warehouse_suppliers(id) on delete set null,
  lead_days integer not null default 0 check (lead_days >= 0),
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  check (target_stock is null or target_stock >= min_stock)
);

create index if not exists warehouse_items_name_idx on public.warehouse_items (name);
create index if not exists warehouse_items_category_idx on public.warehouse_items (category);

create table if not exists public.warehouse_receipts (
  id uuid primary key default gen_random_uuid(),
  document_no text not null unique,
  supplier_id uuid references public.warehouse_suppliers(id) on delete set null,
  supplier_name_snapshot text not null,
  supplier_document_no text,
  receipt_date date not null default current_date,
  status text not null default 'draft' check (status in ('draft','posted','void')),
  subtotal numeric(14,2) not null default 0 check (subtotal >= 0),
  extra_cost numeric(14,2) not null default 0 check (extra_cost >= 0),
  total numeric(14,2) not null default 0 check (total >= 0),
  note text,
  created_by uuid references auth.users(id) on delete set null,
  posted_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  posted_at timestamptz
);

create table if not exists public.warehouse_receipt_lines (
  id uuid primary key default gen_random_uuid(),
  receipt_id uuid not null references public.warehouse_receipts(id) on delete cascade,
  item_id uuid not null references public.warehouse_items(id),
  item_name_snapshot text not null,
  sku_snapshot text,
  unit_snapshot text not null,
  quantity numeric(14,3) not null check (quantity > 0),
  unit_price numeric(14,4) not null check (unit_price >= 0),
  allocated_extra numeric(14,2) not null default 0 check (allocated_extra >= 0),
  landed_unit_cost numeric(14,4) not null default 0 check (landed_unit_cost >= 0),
  line_total numeric(14,2) not null check (line_total >= 0)
);

create index if not exists warehouse_receipt_lines_receipt_idx
  on public.warehouse_receipt_lines(receipt_id);

create table if not exists public.warehouse_stock_movements (
  id uuid primary key default gen_random_uuid(),
  item_id uuid not null references public.warehouse_items(id),
  movement_type text not null check (movement_type in
    ('opening','receipt','writeoff','inventory_adjustment','manual_adjustment','reversal')),
  quantity_delta numeric(14,3) not null check (quantity_delta <> 0),
  balance_after numeric(14,3) not null check (balance_after >= 0),
  unit_cost numeric(14,4) not null default 0 check (unit_cost >= 0),
  document_type text,
  document_id uuid,
  document_no text,
  reason text,
  idempotency_key text unique,
  actor_id uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now()
);

create index if not exists warehouse_movements_item_date_idx
  on public.warehouse_stock_movements(item_id, created_at desc);
create index if not exists warehouse_movements_document_idx
  on public.warehouse_stock_movements(document_type, document_id);

create table if not exists public.warehouse_expenses (
  id uuid primary key default gen_random_uuid(),
  document_no text not null unique,
  expense_date date not null default current_date,
  reason text not null check (reason in ('consumption','waste','expiry','other')),
  note text,
  status text not null default 'draft' check (status in ('draft','posted','void')),
  total numeric(14,2) not null default 0 check (total >= 0),
  created_by uuid references auth.users(id) on delete set null,
  posted_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  posted_at timestamptz
);

create table if not exists public.warehouse_expense_lines (
  id uuid primary key default gen_random_uuid(),
  expense_id uuid not null references public.warehouse_expenses(id) on delete cascade,
  item_id uuid not null references public.warehouse_items(id),
  item_name_snapshot text not null,
  sku_snapshot text,
  unit_snapshot text not null,
  quantity numeric(14,3) not null check (quantity > 0),
  unit_cost_snapshot numeric(14,4) not null check (unit_cost_snapshot >= 0),
  line_total numeric(14,2) not null check (line_total >= 0)
);

create table if not exists public.warehouse_inventory_counts (
  id uuid primary key default gen_random_uuid(),
  document_no text not null unique,
  count_date date not null default current_date,
  status text not null default 'draft' check (status in ('draft','posted','void')),
  note text,
  created_by uuid references auth.users(id) on delete set null,
  posted_by uuid references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  posted_at timestamptz
);

create table if not exists public.warehouse_inventory_lines (
  id uuid primary key default gen_random_uuid(),
  count_id uuid not null references public.warehouse_inventory_counts(id) on delete cascade,
  item_id uuid not null references public.warehouse_items(id),
  item_name_snapshot text not null,
  sku_snapshot text,
  unit_snapshot text not null,
  book_quantity numeric(14,3) not null,
  actual_quantity numeric(14,3) not null check (actual_quantity >= 0),
  unit_cost_snapshot numeric(14,4) not null default 0,
  difference numeric(14,3) generated always as (actual_quantity - book_quantity) stored
);

create table if not exists public.warehouse_audit_log (
  id bigint generated always as identity primary key,
  actor_id uuid references auth.users(id) on delete set null,
  action text not null,
  entity_type text not null,
  entity_id uuid,
  details jsonb not null default '{}'::jsonb,
  created_at timestamptz not null default now()
);

-- Журнал движений является append-only: исправления оформляются отдельными
-- компенсирующими движениями, а не изменением истории.
create or replace function public.warehouse_reject_movement_mutation()
returns trigger language plpgsql
as $$
begin
  raise exception 'Warehouse stock movements are immutable; create a correcting movement instead';
end;
$$;

drop trigger if exists warehouse_movements_immutable on public.warehouse_stock_movements;
create trigger warehouse_movements_immutable
before update or delete on public.warehouse_stock_movements
for each row execute function public.warehouse_reject_movement_mutation();

-- RLS: склад виден только пользователям, явно внесённым в warehouse_users.
alter table public.warehouse_users enable row level security;
alter table public.warehouse_suppliers enable row level security;
alter table public.warehouse_items enable row level security;
alter table public.warehouse_receipts enable row level security;
alter table public.warehouse_receipt_lines enable row level security;
alter table public.warehouse_stock_movements enable row level security;
alter table public.warehouse_expenses enable row level security;
alter table public.warehouse_expense_lines enable row level security;
alter table public.warehouse_inventory_counts enable row level security;
alter table public.warehouse_inventory_lines enable row level security;
alter table public.warehouse_audit_log enable row level security;

drop policy if exists warehouse_users_self_read on public.warehouse_users;
create policy warehouse_users_self_read on public.warehouse_users
for select to authenticated using (user_id = auth.uid() and active);

do $policies$
declare t text;
begin
  foreach t in array array[
    'warehouse_suppliers','warehouse_items','warehouse_receipts',
    'warehouse_receipt_lines','warehouse_stock_movements',
    'warehouse_expenses','warehouse_expense_lines',
    'warehouse_inventory_counts','warehouse_inventory_lines','warehouse_audit_log'
  ] loop
    execute format('drop policy if exists %I on public.%I', t || '_read', t);
    execute format('create policy %I on public.%I for select to authenticated using (public.warehouse_can_access())', t || '_read', t);
    execute format('drop policy if exists %I on public.%I', t || '_insert', t);
    execute format('create policy %I on public.%I for insert to authenticated with check (public.warehouse_can_manage())', t || '_insert', t);
    execute format('drop policy if exists %I on public.%I', t || '_update', t);
    execute format('create policy %I on public.%I for update to authenticated using (public.warehouse_can_manage()) with check (public.warehouse_can_manage())', t || '_update', t);
    execute format('drop policy if exists %I on public.%I', t || '_delete', t);
    execute format('create policy %I on public.%I for delete to authenticated using (public.warehouse_can_manage())', t || '_delete', t);
  end loop;
end
$policies$;

-- Для складских документов и журнала запрещаем прямое удаление/изменение движений
-- триггером; доступ к остальным данным ограничен RLS. Права на последовательность.
grant select, insert, update, delete on
  public.warehouse_suppliers, public.warehouse_items,
  public.warehouse_receipts, public.warehouse_receipt_lines,
  public.warehouse_stock_movements, public.warehouse_expenses,
  public.warehouse_expense_lines, public.warehouse_inventory_counts,
  public.warehouse_inventory_lines, public.warehouse_audit_log
to authenticated;
grant select on public.warehouse_users to authenticated;
grant usage, select on sequence public.warehouse_audit_log_id_seq to authenticated;

commit;
