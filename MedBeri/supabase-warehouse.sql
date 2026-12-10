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
as $function$
  select exists (
    select 1 from public.warehouse_users wu
    where wu.user_id = auth.uid() and wu.active = true
  );
$function$;

create or replace function public.warehouse_can_manage()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $function$
  select exists (
    select 1 from public.warehouse_users wu
    where wu.user_id = auth.uid()
      and wu.active = true
      and wu.role in ('owner','manager')
  );
$function$;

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
as $function$
begin
  raise exception 'Warehouse stock movements are immutable; create a correcting movement instead';
end;
$function$;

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


-- Stock balances and valuation are writable only through audited RPC functions.
revoke insert, update on public.warehouse_items from authenticated;
grant insert (sku,name,category,unit,min_stock,target_stock,supplier_id,lead_days,active)
  on public.warehouse_items to authenticated;
grant update (sku,name,category,unit,min_stock,target_stock,supplier_id,lead_days,active)
  on public.warehouse_items to authenticated;

create or replace function public.warehouse_create_item(
  p_sku text, p_name text, p_category text, p_unit text,
  p_min_stock numeric default 0, p_target_stock numeric default null,
  p_supplier_id uuid default null, p_lead_days integer default 0
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare v_id uuid;
begin
  if not public.warehouse_can_manage() then raise exception 'Warehouse access denied'; end if;
  insert into public.warehouse_items(sku,name,category,unit,min_stock,target_stock,supplier_id,lead_days)
  values(nullif(trim(p_sku),''),trim(p_name),coalesce(nullif(trim(p_category),''),'Товары'),
         trim(p_unit),greatest(coalesce(p_min_stock,0),0),p_target_stock,p_supplier_id,greatest(coalesce(p_lead_days,0),0))
  returning id into v_id;
  insert into public.warehouse_audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'create','item',v_id,jsonb_build_object('name',p_name,'sku',p_sku));
  return v_id;
end;
$function$;
create or replace function public.warehouse_adjust_stock(
  p_item_id uuid, p_new_stock numeric, p_reason text,
  p_new_avg_cost numeric default null
)
returns void
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare v_item public.warehouse_items%rowtype; v_delta numeric(14,3);
begin
  if not public.warehouse_can_manage() then raise exception 'Warehouse access denied'; end if;
  if nullif(trim(p_reason),'') is null then raise exception 'Adjustment reason is required'; end if;
  if p_new_stock is null or p_new_stock < 0 then raise exception 'Invalid stock balance'; end if;
  if p_new_avg_cost is not null and p_new_avg_cost < 0 then raise exception 'Invalid average cost'; end if;
  select * into v_item from public.warehouse_items where id=p_item_id for update;
  if not found then raise exception 'Item not found'; end if;
  v_delta := round(p_new_stock-v_item.stock,3);
  update public.warehouse_items
  set stock=p_new_stock,
      avg_cost=coalesce(p_new_avg_cost,avg_cost),
      updated_at=now()
  where id=p_item_id;
  if v_delta <> 0 then
    insert into public.warehouse_stock_movements(
      item_id,movement_type,quantity_delta,balance_after,unit_cost,reason,actor_id
    ) values(p_item_id,'manual_adjustment',v_delta,p_new_stock,
             coalesce(p_new_avg_cost,v_item.avg_cost),trim(p_reason),auth.uid());
  end if;
  insert into public.warehouse_audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'adjust','item',p_item_id,jsonb_build_object(
    'old_stock',v_item.stock,'new_stock',p_new_stock,
    'old_avg_cost',v_item.avg_cost,'new_avg_cost',coalesce(p_new_avg_cost,v_item.avg_cost),
    'reason',trim(p_reason)));
end;
$function$;
create or replace function public.warehouse_post_receipt(
  p_document_no text,
  p_supplier_name text,
  p_receipt_date date,
  p_supplier_document_no text,
  p_extra_cost numeric,
  p_lines jsonb
)
returns uuid
language plpgsql security definer
set search_path = public, pg_temp
as $function$
declare
  v_receipt_id uuid;
  v_subtotal numeric(14,2);
  v_total numeric(14,2);
  v_line record;
  v_item public.warehouse_items%rowtype;
  v_qty numeric(14,3);
  v_price numeric(14,4);
  v_alloc numeric(14,2);
  v_landed numeric(14,4);
  v_new_stock numeric(14,3);
begin
  if not public.warehouse_can_manage() then raise exception 'Warehouse access denied'; end if;
  if nullif(trim(p_document_no),'') is null or nullif(trim(p_supplier_name),'') is null then
    raise exception 'Document number and supplier are required';
  end if;
  if p_receipt_date is null or p_extra_cost is null or p_extra_cost < 0 then
    raise exception 'Invalid receipt date or extra cost';
  end if;
  if jsonb_typeof(p_lines) is distinct from 'array' or jsonb_array_length(p_lines)=0 then
    raise exception 'Receipt must contain at least one line';
  end if;
  if exists (
    select 1 from jsonb_to_recordset(p_lines) as x(item_id uuid,quantity numeric,unit_price numeric)
    where item_id is null or quantity is null or quantity<=0 or unit_price is null or unit_price<0
  ) then raise exception 'Invalid receipt line'; end if;

  select round(sum(x.quantity*x.unit_price),2)
  into v_subtotal
  from jsonb_to_recordset(p_lines) as x(item_id uuid,quantity numeric,unit_price numeric);
  if p_extra_cost>0 and coalesce(v_subtotal,0)<=0 then
    raise exception 'Cannot allocate extra cost when receipt subtotal is zero';
  end if;
  v_total:=v_subtotal+p_extra_cost;

  insert into public.warehouse_receipts(
    document_no,supplier_name_snapshot,supplier_document_no,receipt_date,
    status,subtotal,extra_cost,total,created_by
  ) values(
    trim(p_document_no),trim(p_supplier_name),nullif(trim(p_supplier_document_no),''),
    p_receipt_date,'draft',v_subtotal,p_extra_cost,v_total,auth.uid()
  ) returning id into v_receipt_id;

  for v_line in
    select x.item_id, sum(x.quantity)::numeric(14,3) as quantity,
           sum(x.quantity*x.unit_price)::numeric(14,2) as line_base,
           case when v_subtotal>0
             then round(p_extra_cost*sum(x.quantity*x.unit_price)/v_subtotal,2)
             else 0 end as allocated_extra,
           (sum(x.quantity*x.unit_price)/sum(x.quantity))::numeric(14,4) as weighted_price
    from jsonb_to_recordset(p_lines) as x(item_id uuid,quantity numeric,unit_price numeric)
    group by x.item_id
    order by x.item_id
  loop
    select * into v_item from public.warehouse_items where id=v_line.item_id and active=true for update;
    if not found then raise exception 'Item % not found or inactive',v_line.item_id; end if;
    v_qty:=v_line.quantity;
    v_price:=v_line.weighted_price;
    v_alloc:=v_line.allocated_extra;
    v_landed:=v_price+(v_alloc/v_qty);
    v_new_stock:=v_item.stock+v_qty;

    insert into public.warehouse_receipt_lines(
      receipt_id,item_id,item_name_snapshot,sku_snapshot,unit_snapshot,
      quantity,unit_price,allocated_extra,landed_unit_cost,line_total
    ) values(
      v_receipt_id,v_item.id,v_item.name,v_item.sku,v_item.unit,
      v_qty,v_price,v_alloc,v_landed,round(v_line.line_base+v_alloc,2)
    );

    update public.warehouse_items
    set stock=v_new_stock,
        avg_cost=case when v_new_stock>0
          then ((v_item.stock*v_item.avg_cost)+(v_qty*v_landed))/v_new_stock
          else v_landed end,
        last_cost=v_price,
        updated_at=now()
    where id=v_item.id;

    insert into public.warehouse_stock_movements(
      item_id,movement_type,quantity_delta,balance_after,unit_cost,
      document_type,document_id,document_no,actor_id
    ) values(
      v_item.id,'receipt',v_qty,v_new_stock,v_landed,
      'receipt',v_receipt_id,trim(p_document_no),auth.uid()
    );
  end loop;

  update public.warehouse_receipts
  set status='posted',posted_by=auth.uid(),posted_at=now()
  where id=v_receipt_id;

  insert into public.warehouse_audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'post','receipt',v_receipt_id,
    jsonb_build_object('document_no',p_document_no,'supplier',p_supplier_name,'total',v_total));
  return v_receipt_id;
end;
$function$;
revoke all on function public.warehouse_create_item(text,text,text,text,numeric,numeric,uuid,integer) from public;
revoke all on function public.warehouse_adjust_stock(uuid,numeric,text,numeric) from public;
revoke all on function public.warehouse_post_receipt(text,text,date,text,numeric,jsonb) from public;
grant execute on function public.warehouse_create_item(text,text,text,text,numeric,numeric,uuid,integer) to authenticated;
grant execute on function public.warehouse_adjust_stock(uuid,numeric,text,numeric) to authenticated;
grant execute on function public.warehouse_post_receipt(text,text,date,text,numeric,jsonb) to authenticated;



-- Документы поступления, журнал движений и аудит записываются только
-- доверенными SECURITY DEFINER RPC-функциями, а не прямыми клиентскими INSERT.
revoke insert, update, delete on public.warehouse_receipts from authenticated;
revoke insert, update, delete on public.warehouse_receipt_lines from authenticated;
revoke insert, update, delete on public.warehouse_stock_movements from authenticated;
revoke insert, update, delete on public.warehouse_audit_log from authenticated;
grant select on public.warehouse_receipts, public.warehouse_receipt_lines,
  public.warehouse_stock_movements, public.warehouse_audit_log to authenticated;


commit;
