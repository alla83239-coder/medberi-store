-- Honey pack-size support for MedBeri.
-- Apply only after exporting data and testing against a separate Supabase project.
-- products.price remains the price for the existing products.weight pack.
-- New honey pack prices are calculated proportionally from that base pack weight.

create or replace function public.medberi_weight_grams(p_weight text)
returns integer
language sql
immutable
set search_path = pg_catalog
as $medberi$
  select case when parsed.weight_g is null or parsed.weight_g <= 0 then 1000 else parsed.weight_g end
  from (
    select case
      when nullif(replace(regexp_replace(coalesce(p_weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 0
      when lower(coalesce(p_weight,'')) like '%кг%'
        then round(replace(regexp_replace(p_weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer
      else round(replace(regexp_replace(p_weight,'[^0-9,.]','','g'),',','.')::numeric)::integer
    end as weight_g
  ) parsed;
$medberi$;
revoke all on function public.medberi_weight_grams(text) from public;

alter table public.order_items
  add column if not exists weight_g integer not null default 0;
alter table public.user_cart_items
  add column if not exists weight_g integer not null default 0;

-- Preserve historical order lines: store each honey product's original pack weight.
update public.order_items oi
set weight_g = public.medberi_weight_grams(p.weight)
from public.products p
where p.id = oi.product_id
  and lower(coalesce(p.category,'')) = 'мёд'
  and oi.weight_g = 0
  and public.medberi_weight_grams(p.weight) > 0;

alter table public.order_items
  drop constraint if exists order_items_weight_g_check;
alter table public.order_items
  add constraint order_items_weight_g_check
  check (weight_g in (0,250,300,350,450,500,650,750,1000));

-- The existing cart is empty in the inspected database. Keep any existing rows
-- as base-pack rows (weight_g=0) and allow separate rows for different packs.
alter table public.user_cart_items
  drop constraint if exists user_cart_items_pkey;
alter table public.user_cart_items
  add constraint user_cart_items_pkey primary key (user_id, product_id, weight_g);
alter table public.user_cart_items
  drop constraint if exists user_cart_items_weight_g_check;
alter table public.user_cart_items
  add constraint user_cart_items_weight_g_check
  check (weight_g in (0,250,300,350,450,500,650,750,1000));

drop function if exists public.create_customer_order(text,text,text,text,text,text,jsonb,date,text);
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
set search_path to 'public','pg_temp'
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
begin
  v_user_id := auth.uid();
  if v_user_id is null then raise exception 'Authentication required'; end if;
  if nullif(trim(p_customer_name), '') is null then raise exception 'Customer name is required'; end if;
  if nullif(trim(p_phone), '') is null then raise exception 'Phone is required'; end if;
  if p_delivery_method not in ('Самовывоз','Доставка') then raise exception 'Invalid delivery method'; end if;
  if p_desired_date is null or p_desired_date < current_date then raise exception 'Choose a valid requested date'; end if;
  if p_desired_slot not in ('10:00–12:00','12:00–14:00','14:00–16:00','16:00–18:00','18:00–19:00') then raise exception 'Choose a valid requested time slot'; end if;
  if jsonb_typeof(p_items) is distinct from 'array' or jsonb_array_length(p_items) = 0 then raise exception 'Order must contain products'; end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_items) as x(product_id text, weight_g integer, quantity integer)
    where nullif(trim(product_id),'') is null
       or quantity is null or quantity < 1 or quantity > 99
       or weight_g is null
  ) then raise exception 'Invalid product, pack size or quantity'; end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_items) as x(product_id text, weight_g integer, quantity integer)
    join public.products p on p.id = x.product_id
    where lower(coalesce(p.category,'')) = 'мёд'
      and (x.weight_g not in (250,300,350,450,500,650,750,1000)
           or public.medberi_weight_grams(p.weight) <= 0)
  ) then raise exception 'Invalid honey pack size or product base weight'; end if;

  if exists (
    select 1
    from jsonb_to_recordset(p_items) as x(product_id text, weight_g integer, quantity integer)
    join public.products p on p.id = x.product_id
    where lower(coalesce(p.category,'')) <> 'мёд' and x.weight_g <> 0
  ) then raise exception 'Pack size is only valid for honey'; end if;

  with requested as (
    select product_id, weight_g, sum(quantity)::integer as quantity
    from jsonb_to_recordset(p_items) as x(product_id text, weight_g integer, quantity integer)
    group by product_id, weight_g
  )
  select
    count(*)::integer,
    count(p.id)::integer,
    coalesce(sum(
      (case when lower(coalesce(p.category,'')) = 'мёд'
        then round(p.price * r.weight_g / public.medberi_weight_grams(p.weight), 2)
        else p.price end) * r.quantity
    ),0)
  into v_requested_count, v_valid_count, v_subtotal
  from requested r
  left join public.products p on p.id = r.product_id and p.active = true;

  if v_requested_count = 0 or v_requested_count <> v_valid_count then
    raise exception 'Product not found or unavailable';
  end if;

  -- 35% discount applies to the first three gift-cozy sets in the order.
  -- If gift sets have different pack prices, the three lowest weight_g rows
  -- are counted first; each discounted unit uses its actual selected-pack price.
  with gift_rows as (
    select
      r.weight_g,
      r.quantity,
      case when lower(coalesce(p.category,'')) = 'мёд'
        then round(p.price * r.weight_g / public.medberi_weight_grams(p.weight), 2)
        else p.price end as unit_price,
      coalesce(sum(r.quantity) over (
        order by r.weight_g
        rows between unbounded preceding and 1 preceding
      ),0) as quantity_before
    from (
      select weight_g, sum(quantity)::integer as quantity
      from jsonb_to_recordset(p_items) as x(product_id text, weight_g integer, quantity integer)
      where product_id = 'gift-cozy'
      group by weight_g
    ) r
    join public.products p on p.id = 'gift-cozy' and p.active = true
  )
  select coalesce(round(sum(
    least(quantity, greatest(3 - quantity_before, 0)) * unit_price * 0.35
  ),2),0)
  into v_gift_discount
  from gift_rows;

  if v_subtotal >= 1500 then
    if p_delivery_method = 'Доставка' then
      v_extra_discount := round(v_subtotal * 0.10,2);
    else
      v_extra_discount := round(v_subtotal * 0.05,2);
    end if;
  end if;

  v_discount := v_gift_discount + v_extra_discount;
  if p_delivery_method = 'Доставка' and v_subtotal < 2000 then
    v_delivery_fee := round(150 * (1 - v_subtotal / 2000),2);
  end if;
  v_total := greatest(0, v_subtotal - v_discount + v_delivery_fee);

  insert into public.orders (
    user_id, customer_name, phone, email, delivery_method, delivery_address,
    customer_comment, subtotal, discount, delivery_fee, total, desired_date, desired_slot
  ) values (
    v_user_id, trim(p_customer_name), trim(p_phone), nullif(trim(p_email),''),
    p_delivery_method, p_delivery_address, p_customer_comment, v_subtotal,
    v_discount, v_delivery_fee, v_total, p_desired_date, p_desired_slot
  )
  returning id, order_number into v_order_id, v_order_number;

  insert into public.order_items(order_id, product_id, product_name, unit_price, quantity, weight_g)
  select
    v_order_id,
    p.id,
    p.name,
    case when lower(coalesce(p.category,'')) = 'мёд'
      then round(p.price * r.weight_g / public.medberi_weight_grams(p.weight),2)
      else p.price end,
    r.quantity,
    r.weight_g
  from (
    select product_id, weight_g, sum(quantity)::integer as quantity
    from jsonb_to_recordset(p_items) as x(product_id text, weight_g integer, quantity integer)
    group by product_id, weight_g
  ) r
  join public.products p on p.id = r.product_id and p.active = true;

  delete from public.user_cart_items where user_id = v_user_id;
  return query select v_order_id, v_order_number, v_total;
end;
$function$;

revoke all on function public.create_customer_order(text,text,text,text,text,text,jsonb,date,text) from public;
grant execute on function public.create_customer_order(text,text,text,text,text,text,jsonb,date,text) to authenticated;
