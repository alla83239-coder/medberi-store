-- MedBeri: persistent catalogue, promotions and customer reviews
-- Run in Supabase SQL Editor after reviewing the project schema.

alter table public.products
  add column if not exists weight text,
  add column if not exists tag text,
  add column if not exists stock integer not null default 0;

create table if not exists public.admin_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

create or replace function public.is_store_admin()
returns boolean
language sql
stable
security definer
set search_path = public, pg_temp
as $$
  select exists(select 1 from public.admin_users a where a.user_id = auth.uid());
$$;

revoke all on function public.is_store_admin() from public;
grant execute on function public.is_store_admin() to anon, authenticated;

create table if not exists public.promotions (
  id text primary key,
  title text not null,
  type text not null check (type in ('product','discount','bundle','threshold')),
  product_id text references public.products(id) on delete set null,
  product_name text,
  value numeric(12,2) not null default 0 check (value >= 0),
  starts_on date not null,
  ends_on date not null,
  description text not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  constraint promotions_dates_check check (ends_on >= starts_on)
);

create table if not exists public.reviews (
  id uuid primary key default gen_random_uuid(),
  user_id uuid not null references auth.users(id) on delete cascade,
  order_id uuid not null references public.orders(id) on delete cascade,
  product_id text not null references public.products(id) on delete restrict,
  product_rating integer not null check (product_rating between 1 and 5),
  body text not null default '',
  author_name text,
  store_reply text,
  status text not null default 'pending' check (status in ('pending','published','rejected')),
  created_at timestamptz not null default now(),
  published_at timestamptz
);

alter table public.reviews add column if not exists store_reply text;

create table if not exists public.review_criteria (
  id uuid primary key default gen_random_uuid(),
  review_id uuid not null references public.reviews(id) on delete cascade,
  criterion_key text not null,
  criterion_label text not null,
  rating integer not null check (rating between 1 and 5),
  created_at timestamptz not null default now()
);

create table if not exists public.order_service_ratings (
  id uuid primary key default gen_random_uuid(),
  order_id uuid not null unique references public.orders(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  rating integer not null check (rating between 1 and 5),
  created_at timestamptz not null default now()
);

alter table public.products enable row level security;
alter table public.promotions enable row level security;
alter table public.admin_users enable row level security;
alter table public.reviews enable row level security;
alter table public.review_criteria enable row level security;
alter table public.order_service_ratings enable row level security;

drop policy if exists "products public active read" on public.products;
create policy "products public active read" on public.products
for select to anon, authenticated using (active = true or public.is_store_admin());

drop policy if exists "products admin manage" on public.products;
create policy "products admin manage" on public.products
for all to authenticated using (public.is_store_admin()) with check (public.is_store_admin());

drop policy if exists "promotions public active read" on public.promotions;
create policy "promotions public active read" on public.promotions
for select to anon, authenticated using (active = true and current_date between starts_on and ends_on);

drop policy if exists "promotions admin manage" on public.promotions;
create policy "promotions admin manage" on public.promotions
for all to authenticated using (public.is_store_admin()) with check (public.is_store_admin());

drop policy if exists "admin users self read" on public.admin_users;
create policy "admin users self read" on public.admin_users
for select to authenticated using (user_id = auth.uid());

drop policy if exists "reviews public published read" on public.reviews;
create policy "reviews public published read" on public.reviews
for select to anon, authenticated using (status = 'published' or user_id = auth.uid() or public.is_store_admin());

drop policy if exists "reviews customer create" on public.reviews;
create policy "reviews customer create" on public.reviews
for insert to authenticated with check (
  user_id = auth.uid()
  and exists (
    select 1 from public.orders o
    join public.order_items oi on oi.order_id = o.id
    where o.id = reviews.order_id and o.user_id = auth.uid() and oi.product_id = reviews.product_id
  )
);

drop policy if exists "reviews admin update" on public.reviews;
create policy "reviews admin update" on public.reviews
for update to authenticated using (public.is_store_admin()) with check (public.is_store_admin());

drop policy if exists "review criteria public read" on public.review_criteria;
create policy "review criteria public read" on public.review_criteria
for select to anon, authenticated using (
  exists(select 1 from public.reviews r where r.id = review_id and (r.status = 'published' or r.user_id = auth.uid() or public.is_store_admin()))
);

drop policy if exists "review criteria owner insert" on public.review_criteria;
create policy "review criteria owner insert" on public.review_criteria
for insert to authenticated with check (
  exists(select 1 from public.reviews r where r.id = review_id and r.user_id = auth.uid() and r.status = 'pending')
);

drop policy if exists "service ratings own create" on public.order_service_ratings;
create policy "service ratings own create" on public.order_service_ratings
for insert to authenticated with check (
  user_id = auth.uid()
  and exists(select 1 from public.orders o where o.id = order_id and o.user_id = auth.uid())
);

drop policy if exists "service ratings admin read" on public.order_service_ratings;
create policy "service ratings admin read" on public.order_service_ratings
for select to authenticated using (user_id = auth.uid() or public.is_store_admin());


insert into public.products (id,name,category,description,price,image_path,weight,tag,stock,active)
values
('souvenir-bee','Вязаная игрушка «Пчёлка»','Сувениры ручной работы','Небольшая вязаная пчёлка ручной работы. Мягкая игрушка-сувенир; размер и состав уточняются.',790,'https://copitohechoamano.com/wp-content/uploads/2023/09/img_1280-scaled.jpeg','1 шт.','Ручная работа',3,true),
('souvenir-bear','Вязаный медвежонок','Сувениры ручной работы','Авторская вязаная игрушка-медвежонок. Каждый экземпляр может немного отличаться.',890,'https://joygiftlondon.com/cdn/shop/files/crochet-cute-teddy-bear-toy-6961368.webp?v=1762469404','1 шт.','Ручная работа',2,true),
('honey-candy','Медовые конфеты ассорти','Медовые сладости','Ассорти медовых конфет. Демонстрационная карточка; состав и вес уточняются.',350,'https://www.miel-factory.com/cdn/shop/collections/BONBON_PROPOLIS.jpg?v=1563399138','150 г','Новинка',10,true),
('cream-honey-classic','Крем-мёд классический','Крем-мёд','Крем-мёд с нежной взбитой текстурой. Демонстрационная карточка; фасовка и происхождение уточняются.',490,'https://kincultureshop.co.za/cdn/shop/files/Raw-Creamed-Honey-500g-38097390633192.png?v=1751977986','250 г','Новинка',8,true),
('cream-honey-berry','Крем-мёд с ягодами','Крем-мёд','Крем-мёд с ягодным вкусом. Демонстрационная карточка; состав и ягоды необходимо подтвердить у магазина.',590,'https://greentouch.pl/userdata/public/gfx/23900/Miod-kremowany-z-malina-220-g-polski-premium.jpg','250 г','',6,true)
on conflict (id) do update set
name=excluded.name,category=excluded.category,description=excluded.description,price=excluded.price,
image_path=excluded.image_path,weight=excluded.weight,tag=excluded.tag,stock=excluded.stock,active=excluded.active;

-- After the store owner's account has been created and email confirmed,
-- add that account to admin_users from the SQL Editor:
-- insert into public.admin_users(user_id)
-- select id from auth.users where email = 'OWNER_EMAIL' on conflict do nothing;


-- Additional products from the store's VK showcase (prices as supplied in the screenshot).
-- Descriptions are intentionally neutral until the owner confirms composition, volume and labeling.
insert into public.products (id,name,category,description,price,image_path,weight,tag,stock,active)
values
('vk-propolis-spray','Прополис-спрей','Пчелопродукты и дополнительные товары','Продукт пчеловодства. Состав, объём и способ применения необходимо уточнить у производителя.',190,'https://images.unsplash.com/photo-1608571423902-eed4a5ad8108?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-elixir-ulcer','Эликсир «Противоязвенный»','Эликсиры и настойки','Эликсир. Состав, объём, назначение и маркировку необходимо уточнить у производителя.',165,'https://images.unsplash.com/photo-1603909223429-69bb7101f420?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-elixir-antiinflammatory','Эликсир «Противовоспалительный»','Эликсиры и настойки','Эликсир. Состав, объём, назначение и маркировку необходимо уточнить у производителя.',185,'https://images.unsplash.com/photo-1603909223429-69bb7101f420?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-elixir-cardiac','Эликсир «Кардиостимулирующий»','Эликсиры и настойки','Эликсир. Состав, объём, назначение и маркировку необходимо уточнить у производителя.',165,'https://images.unsplash.com/photo-1603909223429-69bb7101f420?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-foundation','Вощина','Воск и вощина','Пчелиная вощина. Размер листа, вес и характеристики необходимо уточнить у продавца.',800,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-honey-linden-angelica','Мёд липовый с дягилем','Мёд','Мёд. Фасовка и подробные характеристики уточняются у продавца.',600,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-pollen','Пыльца','Пыльца и перга','Цветочная пыльца. Фасовка и характеристики уточняются у продавца.',200,'https://images.unsplash.com/photo-1599940824399-b87987ceb72a?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-perga','Перга','Пыльца и перга','Продукт пчеловодства. Фасовка и характеристики уточняются у продавца.',300,'https://images.unsplash.com/photo-1599940824399-b87987ceb72a?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-propolis','Прополис','Пчелопродукты и дополнительные товары','Натуральный прополис. Цена на витрине VK указана за 1 г; фасовка уточняется.',8,'https://images.unsplash.com/photo-1608571423902-eed4a5ad8108?auto=format&fit=crop&w=900&q=85','1 г','',0,true),
('vk-honey-taiga','Мёд таёжное разнотравье','Мёд','Мёд таёжное разнотравье. Фасовка и характеристики уточняются у продавца.',500,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-honey-donnik','Мёд донниковый','Мёд','Донниковый мёд. Фасовка и характеристики уточняются у продавца.',500,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true)
on conflict (id) do update set name=excluded.name,category=excluded.category,description=excluded.description,price=excluded.price,image_path=excluded.image_path,weight=excluded.weight,tag=excluded.tag,active=excluded.active;


-- Additional VK catalogue items and categories.
-- Product descriptions stay neutral until the manufacturer confirms label details.
insert into public.products (id,name,category,description,price,image_path,weight,tag,stock,active)
values
('vk-propolis-spray','Прополис-спрей','Пчелопродукты и дополнительные товары','Прополис-спрей. Состав, объём и сведения с этикетки уточняются у производителя.',190,'https://images.unsplash.com/photo-1608571423902-eed4a5ad8108?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-elixir-ulcer','Эликсир «Противоязвенный»','Эликсиры и настойки','Эликсир. Полный состав, объём и сведения с этикетки уточняются у производителя.',165,'https://images.unsplash.com/photo-1603909223429-69bb7101f420?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-elixir-antiinflammatory','Эликсир «Противовоспалительный»','Эликсиры и настойки','Эликсир. Полный состав, объём и сведения с этикетки уточняются у производителя.',185,'https://images.unsplash.com/photo-1603909223429-69bb7101f420?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-elixir-cardiac','Эликсир «Кардиостимулирующий»','Эликсиры и настойки','Эликсир. Полный состав, объём и сведения с этикетки уточняются у производителя.',165,'https://images.unsplash.com/photo-1603909223429-69bb7101f420?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-foundation','Вощина','Воск и вощина','Пчелиная вощина. Размер листа, вес и характеристики уточняются у продавца.',800,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-honey-linden-angelica','Мёд липовый с дягилем','Мёд','Липовый мёд с дягилем. Фасовка и характеристики уточняются у продавца.',600,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-pollen','Пыльца','Пыльца и перга','Цветочная пыльца. Фасовка и характеристики уточняются у продавца.',200,'https://images.unsplash.com/photo-1599940824399-b87987ceb72a?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-perga','Перга','Пыльца и перга','Перга. Фасовка и характеристики уточняются у продавца.',300,'https://images.unsplash.com/photo-1599940824399-b87987ceb72a?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-propolis','Прополис','Пчелопродукты и дополнительные товары','Натуральный прополис. На витрине VK указана цена 8 ₽; единица продажи и фасовка требуют подтверждения.',8,'https://images.unsplash.com/photo-1608571423902-eed4a5ad8108?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-honey-taiga','Мёд таёжное разнотравье','Мёд','Мёд таёжное разнотравье. Фасовка и характеристики уточняются у продавца.',500,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true),
('vk-honey-donnik','Мёд донниковый','Мёд','Донниковый мёд. Фасовка и характеристики уточняются у продавца.',500,'https://images.unsplash.com/photo-1587049352851-8d4e89133924?auto=format&fit=crop&w=900&q=85','уточняется','',0,true)
on conflict (id) do update set name=excluded.name,category=excluded.category,description=excluded.description,price=excluded.price,image_path=excluded.image_path,weight=excluded.weight,tag=excluded.tag,active=excluded.active;
