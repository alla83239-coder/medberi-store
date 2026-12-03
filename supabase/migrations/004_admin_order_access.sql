-- Allow verified store administrators to manage orders in the admin panel.
-- Customers retain read-only access to their own orders; checkout remains RPC-only.

drop policy if exists "orders admin read" on public.orders;
create policy "orders admin read" on public.orders
for select to authenticated
using (public.is_store_admin());

drop policy if exists "orders admin update" on public.orders;
create policy "orders admin update" on public.orders
for update to authenticated
using (public.is_store_admin())
with check (public.is_store_admin());

drop policy if exists "order items admin read" on public.order_items;
create policy "order items admin read" on public.order_items
for select to authenticated
using (public.is_store_admin());
