-- MedBeri owner catalog: fields used by the admin inventory editor
alter table public.products
  add column if not exists tag text,
  add column if not exists stock integer not null default 0;
