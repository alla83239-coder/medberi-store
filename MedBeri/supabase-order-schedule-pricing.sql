-- MedBeri: order delivery pricing and requested fulfillment schedule
-- Run once in Supabase SQL Editor.
alter table public.orders
  add column if not exists discount numeric(12,2) not null default 0,
  add column if not exists delivery_fee numeric(12,2) not null default 0,
  add column if not exists desired_date date,
  add column if not exists desired_slot text;

drop function if exists public.create_customer_order(text,text,text,text,text,text,jsonb);

create or replace function public.create_customer_order(
  p_customer_name text,
  p_phone text,
  p_email text,
  p_delivery_method text,
  p_delivery_address text,
  p_customer_comment text,
  p_items jsonb,
  p_desired_date date,
  p_desired_slot text
)
returns table(created_order_id uuid, created_order_number bigint, created_total numeric)
language plpgsql
security definer
set search_path to 'public', 'pg_temp'
as $function$
declare
  v_user_id uuid;
  v_order_id uuid;
  v_order_number bigint;
  v_subtotal numeric(12,2);
  v_gift_discount numeric(12,2) := 0;
  v_extra_discount numeric(12,2) := 0;
  v_discount numeric(12,2) := 0;
  v_delivery_fee numeric(12,2) := 0;
  v_total numeric(12,2);
  v_requested_count integer;
  v_valid_count integer;
  v_gift_qty integer := 0;
  v_gift_price numeric(12,2) := 0;
begin
  v_user_id := auth.uid();
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if nullif(trim(p_customer_name), '') is null then raise exception 'Customer name is required'; end if;
  if nullif(trim(p_phone), '') is null then raise exception 'Phone is required'; end if;
  if p_delivery_method not in ('Самовывоз','Доставка') then raise exception 'Invalid delivery method'; end if;
  if p_desired_date is null or p_desired_date < current_date then raise exception 'Choose a valid requested date'; end if;
  if p_desired_slot not in ('10:00–12:00','12:00–14:00','14:00–16:00','16:00–18:00','18:00–19:00') then raise exception 'Choose a valid requested time slot'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items)=0 then raise exception 'Order must contain products'; end if;
  if exists (
    select 1 from jsonb_to_recordset(p_items) as x(product_id text, quantity integer)
    where nullif(trim(product_id),'') is null or quantity is null or quantity < 1 or quantity > 99
  ) then raise exception 'Invalid product or quantity'; end if;

  with requested as (
    select product_id,sum(quantity)::integer quantity
    from jsonb_to_recordset(p_items) as x(product_id text,quantity integer)
    group by product_id
  )
  select count(*)::integer,count(p.id)::integer,coalesce(sum(p.price*r.quantity),0)
  into v_requested_count,v_valid_count,v_subtotal
  from requested r
  left join public.products p on p.id=r.product_id and p.active=true;
  if v_requested_count=0 or v_requested_count<>v_valid_count then raise exception 'Product not found or unavailable'; end if;

  select coalesce(sum(r.quantity),0),coalesce(max(p.price),0)
  into v_gift_qty,v_gift_price
  from jsonb_to_recordset(p_items) as r(product_id text,quantity integer)
  join public.products p on p.id=r.product_id and p.active=true
  where r.product_id='gift-cozy';
  v_gift_discount := round(least(3,v_gift_qty)*v_gift_price*0.35,2);
  if v_subtotal >= 1500 then
    if p_delivery_method='Доставка' then v_extra_discount:=round(v_subtotal*0.10,2);
    else v_extra_discount:=round(v_subtotal*0.05,2); end if;
  end if;
  v_discount:=v_gift_discount+v_extra_discount;
  if p_delivery_method='Доставка' and v_subtotal < 2000 then
    v_delivery_fee:=round(150*(1-v_subtotal/2000),2);
  end if;
  v_total:=greatest(0,v_subtotal-v_discount+v_delivery_fee);

  insert into public.orders (
    user_id,customer_name,phone,email,delivery_method,delivery_address,
    customer_comment,subtotal,discount,delivery_fee,total,desired_date,desired_slot
  ) values (
    v_user_id,trim(p_customer_name),trim(p_phone),nullif(trim(p_email),''),
    p_delivery_method,p_delivery_address,p_customer_comment,v_subtotal,
    v_discount,v_delivery_fee,v_total,p_desired_date,p_desired_slot
  ) returning id,order_number into v_order_id,v_order_number;

  insert into public.order_items(order_id,product_id,product_name,unit_price,quantity)
  select v_order_id,p.id,p.name,p.price,r.quantity
  from (
    select product_id,sum(quantity)::integer quantity
    from jsonb_to_recordset(p_items) as x(product_id text,quantity integer)
    group by product_id
  ) r
  join public.products p on p.id=r.product_id and p.active=true;

  delete from public.user_cart_items where user_id=v_user_id;
  return query select v_order_id,v_order_number,v_total;
end;
$function$;


revoke all on function public.create_customer_order(text,text,text,text,text,text,jsonb,date,text) from public;
grant execute on function public.create_customer_order(text,text,text,text,text,text,jsonb,date,text) to authenticated;
