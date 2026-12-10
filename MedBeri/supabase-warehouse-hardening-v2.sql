-- МёдБери: безопасное усиление складского контура v2.
-- Применять ПОСЛЕ supabase-warehouse.sql. Существующие записи не удаляются.
begin;

alter table public.warehouse_receipts
  add column if not exists idempotency_key text;

create unique index if not exists warehouse_receipts_idempotency_key_uq
  on public.warehouse_receipts(idempotency_key)
  where idempotency_key is not null;

-- Старую точку входа закрываем для клиентов: иначе её можно обойти без ключа.
revoke execute on function public.warehouse_post_receipt(text,text,date,text,numeric,jsonb)
  from public, anon, authenticated;

-- Новая точка входа сериализует повторы по ключу. Повторный запрос возвращает
-- уже созданный документ и не повторяет приход. Ключ должен сохраняться клиентом
-- при сетевом retry одной и той же операции.
create or replace function public.warehouse_post_receipt(
  p_document_no text,
  p_supplier_name text,
  p_receipt_date date,
  p_supplier_document_no text,
  p_extra_cost numeric,
  p_lines jsonb,
  p_idempotency_key text,
  p_supplier_id uuid default null
)
returns uuid
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_id uuid;
  v_supplier_name text := nullif(trim(p_supplier_name),'');
begin
  if not public.warehouse_can_manage() then
    raise exception 'Warehouse access denied';
  end if;
  if nullif(trim(p_idempotency_key),'') is null then
    raise exception 'Idempotency key is required';
  end if;

  perform pg_advisory_xact_lock(hashtextextended(trim(p_idempotency_key), 0));

  select id into v_id
  from public.warehouse_receipts
  where idempotency_key = trim(p_idempotency_key);

  if v_id is not null then
    return v_id;
  end if;

  if p_supplier_id is not null then
    select name into v_supplier_name
    from public.warehouse_suppliers
    where id = p_supplier_id and active = true;
    if v_supplier_name is null then
      raise exception 'Supplier not found or inactive';
    end if;
  end if;

  if v_supplier_name is null then
    raise exception 'Supplier is required';
  end if;

  -- Существующая проверенная процедура выполняет атомарное проведение.
  v_id := public.warehouse_post_receipt(
    p_document_no, v_supplier_name, p_receipt_date,
    p_supplier_document_no, p_extra_cost, p_lines
  );

  update public.warehouse_receipts
  set supplier_id = p_supplier_id,
      idempotency_key = trim(p_idempotency_key)
  where id = v_id;

  return v_id;
end;
$function$;

revoke all on function public.warehouse_post_receipt(text,text,date,text,numeric,jsonb,text,uuid)
  from public, anon;
grant execute on function public.warehouse_post_receipt(text,text,date,text,numeric,jsonb,text,uuid)
  to authenticated;

-- Не допускаем незарегистрированного изменения средней стоимости через
-- корректировку количества. Для переоценки предусмотрена отдельная операция
-- с обязательным основанием и отдельной записью аудита.
create or replace function public.warehouse_adjust_stock(
  p_item_id uuid,
  p_new_stock numeric,
  p_reason text,
  p_new_avg_cost numeric default null
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_item public.warehouse_items%rowtype;
  v_delta numeric(14,3);
begin
  if not public.warehouse_can_manage() then
    raise exception 'Warehouse access denied';
  end if;
  if nullif(trim(p_reason),'') is null then
    raise exception 'Adjustment reason is required';
  end if;
  if p_new_stock is null or p_new_stock < 0 then
    raise exception 'Invalid stock balance';
  end if;
  if p_new_avg_cost is not null then
    raise exception 'Change average cost using warehouse_revalue_stock';
  end if;

  select * into v_item
  from public.warehouse_items
  where id = p_item_id
  for update;

  if not found then raise exception 'Item not found'; end if;

  v_delta := round(p_new_stock - v_item.stock, 3);

  update public.warehouse_items
  set stock = p_new_stock, updated_at = now()
  where id = p_item_id;

  if v_delta <> 0 then
    insert into public.warehouse_stock_movements(
      item_id,movement_type,quantity_delta,balance_after,unit_cost,reason,actor_id
    ) values (
      p_item_id,'manual_adjustment',v_delta,p_new_stock,
      v_item.avg_cost,trim(p_reason),auth.uid()
    );
  end if;

  insert into public.warehouse_audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'adjust_stock','item',p_item_id,jsonb_build_object(
    'old_stock',v_item.stock,'new_stock',p_new_stock,'reason',trim(p_reason)
  ));
end;
$function$;

create or replace function public.warehouse_revalue_stock(
  p_item_id uuid,
  p_new_avg_cost numeric,
  p_reason text
)
returns void
language plpgsql
security definer
set search_path = public, pg_temp
as $function$
declare
  v_old_cost numeric(14,4);
begin
  if not public.warehouse_can_manage() then
    raise exception 'Warehouse access denied';
  end if;
  if p_new_avg_cost is null or p_new_avg_cost < 0 then
    raise exception 'Invalid average cost';
  end if;
  if nullif(trim(p_reason),'') is null then
    raise exception 'Revaluation reason is required';
  end if;

  select avg_cost into v_old_cost
  from public.warehouse_items
  where id = p_item_id and active = true
  for update;

  if not found then raise exception 'Item not found or inactive'; end if;

  update public.warehouse_items
  set avg_cost = p_new_avg_cost, updated_at = now()
  where id = p_item_id;

  insert into public.warehouse_audit_log(actor_id,action,entity_type,entity_id,details)
  values(auth.uid(),'revalue_cost','item',p_item_id,jsonb_build_object(
    'old_avg_cost',v_old_cost,'new_avg_cost',p_new_avg_cost,'reason',trim(p_reason)
  ));
end;
$function$;

revoke all on function public.warehouse_revalue_stock(uuid,numeric,text)
  from public, anon;
grant execute on function public.warehouse_revalue_stock(uuid,numeric,text)
  to authenticated;

commit;
