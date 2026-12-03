-- READ-ONLY preflight for the honey packaging migration.
-- Run this first in the target Supabase SQL Editor. It does not modify data.

-- 1) Honey product weights that the migration can or cannot interpret.
select
  id,
  name,
  category,
  weight,
  case
    when nullif(replace(regexp_replace(coalesce(weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 0
    when lower(coalesce(weight,'')) like '%кг%'
      then round(replace(regexp_replace(weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer
    else round(replace(regexp_replace(weight,'[^0-9,.]','','g'),',','.')::numeric)::integer
  end as parsed_weight_g,
  case
    when lower(coalesce(category,'')) <> 'мёд' then 'not_honey_category'
    when case
    when nullif(replace(regexp_replace(coalesce(weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 0
    when lower(coalesce(weight,'')) like '%кг%'
      then round(replace(regexp_replace(weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer
    else round(replace(regexp_replace(weight,'[^0-9,.]','','g'),',','.')::numeric)::integer
  end <= 0 then 'BLOCK: unknown base weight'
    else 'ok'
  end as migration_status
from public.products
where lower(coalesce(category,'')) = 'мёд'
order by name;

-- 2) Existing order lines whose honey base weight would violate the migration constraint.
-- This query mirrors the backfill rule used by the migration.
select
  oi.id as order_item_id,
  oi.order_id,
  oi.product_id,
  p.name,
  p.weight,
  case
    when nullif(replace(regexp_replace(coalesce(p.weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 0
    when lower(coalesce(p.weight,'')) like '%кг%'
      then round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer
    else round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric)::integer
  end as parsed_weight_g
from public.order_items oi
join public.products p on p.id = oi.product_id
where lower(coalesce(p.category,'')) = 'мёд'
  and case
    when nullif(replace(regexp_replace(coalesce(p.weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 0
    when lower(coalesce(p.weight,'')) like '%кг%'
      then round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer
    else round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric)::integer
  end > 0
  and case
    when nullif(replace(regexp_replace(coalesce(p.weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 0
    when lower(coalesce(p.weight,'')) like '%кг%'
      then round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer
    else round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric)::integer
  end not in (0,250,300,350,450,500,650,750,1000)
order by p.name;

-- 3) Historical honey order lines with an unparseable base weight.
-- These remain weight_g=0 after backfill; inspect before production rollout.
select
  oi.id as order_item_id,
  oi.order_id,
  oi.product_id,
  p.name,
  p.weight
from public.order_items oi
join public.products p on p.id = oi.product_id
where lower(coalesce(p.category,'')) = 'мёд'
  and case
    when nullif(replace(regexp_replace(coalesce(p.weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 0
    when lower(coalesce(p.weight,'')) like '%кг%'
      then round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer
    else round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric)::integer
  end <= 0
order by p.name;

-- 4) Cart primary key and existing rows (read-only).
select
  tc.constraint_name,
  string_agg(kcu.column_name, ', ' order by kcu.ordinal_position) as primary_key_columns
from information_schema.table_constraints tc
join information_schema.key_column_usage kcu
  on kcu.constraint_name = tc.constraint_name
 and kcu.constraint_schema = tc.constraint_schema
where tc.table_schema = 'public'
  and tc.table_name = 'user_cart_items'
  and tc.constraint_type = 'PRIMARY KEY'
group by tc.constraint_name;

select count(*) as current_cart_rows
from public.user_cart_items;

-- 5) Existing order_items weight check constraints.
select
  conname,
  pg_get_constraintdef(oid) as definition
from pg_constraint
where conrelid = 'public.order_items'::regclass
  and contype = 'c'
order by conname;
