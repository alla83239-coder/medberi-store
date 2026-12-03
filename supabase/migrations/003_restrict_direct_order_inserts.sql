-- Prevent authenticated customers from creating orders directly through the REST API.
-- Customer checkout uses create_customer_order(), a SECURITY DEFINER RPC that
-- validates the cart, calculates prices/discounts server-side, and inserts
-- both the order and its line items atomically.
--
-- This migration changes only an RLS policy; it does not modify existing rows.
drop policy if exists "orders own create" on public.orders;

-- Verification: this should return no INSERT policy for authenticated customers
-- on public.orders. The SECURITY DEFINER checkout RPC remains executable by
-- authenticated users and is not blocked by this policy removal.
select policyname, cmd, roles
from pg_policies
where schemaname = 'public'
  and tablename = 'orders'
  and cmd = 'INSERT';
