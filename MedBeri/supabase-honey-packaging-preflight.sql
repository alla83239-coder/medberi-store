-- READ-ONLY preflight for the honey packaging migration.
-- All honey products share the same pack-size selector. If the source weight is
-- blank or unparseable, its price is treated as the price per 1 kg.
-- Run before the migration; this script does not modify data.

with honey as (
  select
    p.id, p.name, p.category, p.weight,
    case
      when nullif(replace(regexp_replace(coalesce(p.weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 1000
      when lower(coalesce(p.weight,'')) like '%кг%'
        then coalesce(nullif(round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer,0),1000)
      else coalesce(nullif(round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric)::integer,0),1000)
    end as effective_base_weight_g
  from public.products p
  where lower(coalesce(p.category,'')) = 'мёд'
)
select id, name, category, weight, effective_base_weight_g,
  case when effective_base_weight_g = 1000 and
    nullif(replace(regexp_replace(coalesce(weight,''),'[^0-9,.]','','g'),',','.'),'') is null
    then 'ok: default 1 kg base price' else 'ok' end as migration_status
from honey
order by name;

-- Historical order lines: the migration backfills parsed weights, and uses 1 kg
-- when the source catalog weight is blank or unparseable.
select
  oi.id as order_item_id, oi.order_id, oi.product_id, p.name, p.weight,
  case
    when nullif(replace(regexp_replace(coalesce(p.weight,''),'[^0-9,.]','','g'),',','.'),'') is null then 1000
    when lower(coalesce(p.weight,'')) like '%кг%'
      then coalesce(nullif(round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric*1000)::integer,0),1000)
    else coalesce(nullif(round(replace(regexp_replace(p.weight,'[^0-9,.]','','g'),',','.')::numeric)::integer,0),1000)
  end as effective_base_weight_g
from public.order_items oi
join public.products p on p.id = oi.product_id
where lower(coalesce(p.category,'')) = 'мёд'
order by p.name;

-- Cart primary key and existing rows (read-only).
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

select count(*) as current_cart_rows from public.user_cart_items;

-- Existing order_items weight check constraints.
select conname, pg_get_constraintdef(oid) as definition
from pg_constraint
where conrelid = 'public.order_items'::regclass
  and contype = 'c'
order by conname;
