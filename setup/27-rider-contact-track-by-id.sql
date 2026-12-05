-- Step 27: tracking page shows the delivery partner's name + phone once the order is out for delivery,
-- and customers can find their order with Order ID + phone number (no link needed).

create or replace function public.order_payment(p_code text, p_token uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.expire_unpaid();
  select jsonb_build_object('code', o.code, 'name', o.name, 'amount', o.amount, 'status', o.status, 'paid', o.paid,
           'slot', o.slot, 'cancel_reason', o.cancel_reason, 'created_at', o.created_at, 'ready', o.ready,
           'cancel_fee', o.cancel_fee, 'refund_status', o.refund_status, 'free_item', o.free_item,
           'items', o.items, 'total_kg', o.total_kg, 'note', o.note, 'lat', o.lat, 'lng', o.lng,
           'rider_lat', o.rider_lat, 'rider_lng', o.rider_lng, 'rider_at', o.rider_at,
           -- partner details only while the order is on the way
           'rider_name', case when o.paid and o.status = 'out_for_delivery' then s.name end,
           'rider_phone', case when o.paid and o.status = 'out_for_delivery' then s.phone end,
           'upi_id', (select value from public.settings where key = 'upi_id'),
           'shop_phone', (select value from public.settings where key = 'shop_phone'))
    into r from public.orders o left join public.staff s on s.user_id = o.partner_id
   where o.code = p_code and o.pay_token = p_token;
  return r;
end $$;
grant execute on function public.order_payment(text, uuid) to anon, authenticated;

-- Order ID + the phone number used for the order -> the private tracking link token
create or replace function public.find_order(p_code text, p_phone text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; ph text := right(regexp_replace(coalesce(p_phone,''), '\D', '', 'g'), 10);
begin
  if length(ph) <> 10 or length(coalesce(p_code,'')) < 4 then return null; end if;
  select jsonb_build_object('code', o.code, 'token', o.pay_token) into r
    from public.orders o
   where upper(o.code) = upper(trim(p_code))
     and right(regexp_replace(coalesce(o.phone,''), '\D', '', 'g'), 10) = ph
   order by o.created_at desc limit 1;
  return r;
end $$;
revoke all on function public.find_order(text, text) from public;
grant execute on function public.find_order(text, text) to anon, authenticated;

select 'TAMANNA_STEP27_OK' as result;
