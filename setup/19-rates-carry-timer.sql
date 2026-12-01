-- Step 19: if today's rate is not set yet, keep using the last rate (customers never see "no price");
-- unpaid orders now get 10 minutes to pay.
create or replace function public.rate_of(p_item text) returns numeric
language sql stable security definer set search_path = public as $$
  select price from public.prices where item_id = p_item and price > 0
$$;

create or replace function public.rates_status() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'stale', coalesce(json_agg(item_id) filter (where price > 0 and (set_on is null or set_on < (now() at time zone 'Asia/Kolkata')::date or extract(hour from (now() at time zone 'Asia/Kolkata')) >= 22)), '[]'::json),
    'missing', coalesce(json_agg(item_id) filter (where coalesce(price,0) <= 0 and active), '[]'::json))
  from public.prices where active
$$;
grant execute on function public.rates_status() to authenticated;

create or replace function public.expire_unpaid() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.orders set status = 'cancelled', cancel_reason = 'Payment not received in 10 minutes'
   where status = 'new' and not paid and amount is not null and created_at < now() - interval '10 minutes';
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function public.expire_unpaid() to anon, authenticated;
select 'TAMANNA_STEP19_OK' as result;
