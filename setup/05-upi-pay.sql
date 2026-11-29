-- Step 5: free UPI payment page. Each order gets a secret pay link; the page shows the amount
-- and opens the customer's UPI app with the amount already filled in.
alter table public.orders add column if not exists pay_token uuid not null default gen_random_uuid();

create or replace function public.order_payment(p_code text, p_token uuid)
returns jsonb
language sql
security definer
set search_path = public
as $$
  select jsonb_build_object(
    'code', o.code,
    'name', o.name,
    'amount', o.amount,
    'status', o.status,
    'paid', o.paid,
    'slot', o.slot,
    'upi_id', (select value from public.settings where key = 'upi_id'),
    'shop_phone', (select value from public.settings where key = 'shop_phone')
  )
  from public.orders o
  where o.code = p_code and o.pay_token = p_token;
$$;

revoke all on function public.order_payment(text, uuid) from public;
grant execute on function public.order_payment(text, uuid) to anon, authenticated;
