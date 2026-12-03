-- Harden customer review and service-rating inserts.
-- The initial schema and feature patch used different policy names.
-- PostgreSQL permissive policies are OR-combined, so both older policies
-- must be removed before the stricter rules can take effect.

drop policy if exists "reviews own create" on public.reviews;
drop policy if exists "reviews customer create" on public.reviews;

create policy "reviews own create" on public.reviews
for insert to authenticated
with check (
  user_id = auth.uid()
  and status = 'pending'
  and published_at is null
  and exists (
    select 1
    from public.orders o
    join public.order_items oi on oi.order_id = o.id
    where o.id = reviews.order_id
      and o.user_id = auth.uid()
      and oi.product_id = reviews.product_id
      and o.status in ('completed', 'ready_for_pickup')
  )
);

drop policy if exists "service rating own create" on public.order_service_ratings;
drop policy if exists "service ratings own create" on public.order_service_ratings;

create policy "service rating own create" on public.order_service_ratings
for insert to authenticated
with check (
  user_id = auth.uid()
  and exists (
    select 1
    from public.orders o
    where o.id = order_service_ratings.order_id
      and o.user_id = auth.uid()
      and o.status in ('completed', 'ready_for_pickup')
  )
);
