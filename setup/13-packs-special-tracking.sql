-- Step 13: masala packs + kabab cut, special booking (6 kg+ lower rate), festival pre-booking day,
-- order note, rider live location.
alter table public.prices add column if not exists unit text not null default 'kg';
insert into public.prices(item_id, name, unit) values
  ('kabab','Chicken Kabab Cut','kg'),
  ('m_chicken','Chicken Masala (pack)','pc'),
  ('m_biryani','Biryani Masala (pack)','pc'),
  ('m_kabab','Kabab / Tandoori Masala (pack)','pc'),
  ('m_gg','Ginger Garlic Paste (pack)','pc'),
  ('m_lemon','Lemon (3 pcs)','pc')
on conflict (item_id) do update set unit = excluded.unit, name = excluded.name;

insert into public.settings(key, value) values ('bulk_off',''),('special_day',''),('special_label','') on conflict (key) do nothing;

alter table public.orders add column if not exists note text;
alter table public.orders add column if not exists rider_lat double precision;
alter table public.orders add column if not exists rider_lng double precision;
alter table public.orders add column if not exists rider_at timestamptz;

create or replace function public.public_info() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'open', coalesce((select value from public.settings where key = 'store_open'),'true') = 'true',
    'bulk_off', nullif((select value from public.settings where key = 'bulk_off'),''),
    'special_day', case when nullif((select value from public.settings where key = 'special_day'),'')::date >= (now() at time zone 'Asia/Kolkata')::date
                        then (select value from public.settings where key = 'special_day') end,
    'special_label', nullif((select value from public.settings where key = 'special_label'),''))
$$;
grant execute on function public.public_info() to anon, authenticated;

create or replace function public.place_order(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_phone text := right(regexp_replace(coalesce(p->>'phone',''),'\D','','g'),10);
  v_lat double precision := (p->>'lat')::double precision;
  v_lng double precision := (p->>'lng')::double precision;
  v_kg numeric := 0; v_item jsonb; v_free boolean := false; v_q numeric; v_rate numeric;
  v_amount numeric := 0; v_priced boolean := true;
  v_code text; v_open int; c public.customers; v_token uuid; v_ftype text; v_ref text; v_unit text; v_kgp numeric := 0; v_bulk numeric; v_special date;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_date date := coalesce(nullif(p->>'date','')::date, (now() at time zone 'Asia/Kolkata')::date);
begin
  perform public.expire_unpaid();
  if length(v_phone) <> 10 then raise exception 'Invalid phone'; end if;
  if coalesce(trim(p->>'name'),'') = '' then raise exception 'Name required'; end if;
  if v_lat is null or v_lng is null or not public.in_zone(v_lat, v_lng) then
    raise exception 'Outside delivery zone'; end if;
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 or jsonb_array_length(p->'items') > 10 then
    raise exception 'Invalid items'; end if;
  for v_item in select * from jsonb_array_elements(p->'items') loop
    v_unit := coalesce((select unit from public.prices where item_id = v_item->>'id'), 'kg');
    v_q := least(greatest(coalesce((v_item->>'kg')::numeric,0),0), case when v_unit = 'kg' then 50 else 10 end);
    if v_unit = 'kg' then v_kg := v_kg + v_q; end if;
    v_rate := public.rate_of(v_item->>'id');
    if v_rate is null then v_priced := false;
    else
      v_amount := v_amount + v_q * v_rate;
      if v_unit = 'kg' then v_kgp := v_kgp + v_q; end if;
    end if;
  end loop;
  if v_kg < 1 then raise exception 'Minimum order is 1 kg'; end if;
  -- special booking: 6 kg or more gets a lower rate per kg
  v_bulk := coalesce(nullif((select value from public.settings where key = 'bulk_off'),'')::numeric, 0);
  if v_kg >= 6 and v_bulk > 0 then v_amount := greatest(v_amount - v_kgp * v_bulk, 0); end if;
  v_special := nullif((select value from public.settings where key = 'special_day'),'')::date;
  if not ((v_date between v_today and v_today + 1) or (v_special is not null and v_date = v_special and v_special >= v_today)) then
    raise exception 'Invalid delivery date'; end if;
  -- slot capacity: shown full at 25, hard stop at 27
  if (select count(*) from public.orders where delivery_date = v_date and status <> 'cancelled'
        and public.slot_key(slot) = public.slot_key(p->>'slot')) >= 27 then
    raise exception 'Slot full'; end if;

  select count(*) into v_open from public.orders
   where phone = v_phone and status in ('new','confirmed','out_for_delivery')
     and created_at > now() - interval '2 days';
  if v_open >= 3 then raise exception 'Too many open orders'; end if;

  -- each unpaid order gets a unique amount (a few paise added if needed) so a payment can be matched to it
  if v_priced then
    v_amount := round(v_amount);
    while exists (select 1 from public.orders where amount = v_amount and not paid and status <> 'cancelled'
                   and created_at > now() - interval '2 days') loop
      v_amount := round(v_amount) + (floor(random()*98)+1)/100.0;
    end loop;
  end if;

  insert into public.customers(phone, name) values (v_phone, left(trim(p->>'name'),60))
  on conflict (phone) do update set name = excluded.name;

  select * into c from public.customers where phone = v_phone for update;
  -- referral link (?ref=phone) counts only for a brand-new customer
  v_ref := right(regexp_replace(coalesce(p->>'ref',''),'\D','','g'),10);
  if c.total_orders = 0 and c.referred_by is null and length(v_ref) = 10 and v_ref <> v_phone
     and exists (select 1 from public.customers where phone = v_ref and total_orders > 0) then
    update public.customers set referred_by = v_ref where phone = v_phone;
  end if;
  if c.rewards_pending > 0 then
    v_free := true; v_ftype := '500g';
    update public.customers set rewards_pending = rewards_pending - 1 where phone = v_phone;
  elsif c.eggs_pending > 0 then
    v_free := true; v_ftype := 'egg';
    update public.customers set eggs_pending = eggs_pending - 1 where phone = v_phone;
  end if;

  v_code := 'T' || to_char(now() at time zone 'Asia/Kolkata','DDMM') || '-' || lpad((floor(random()*9000)+1000)::text,4,'0');

  insert into public.orders(code, phone, name, apartment, flat, address, lat, lng, near, items, total_kg, slot, free_item, free_type, delivery_date, amount, note)
  values (v_code, v_phone, left(trim(p->>'name'),60), left(p->>'apartment',80), left(p->>'flat',40),
          left(p->>'address',240), v_lat, v_lng, left(p->>'near',60), p->'items', v_kg,
          left(coalesce(p->>'slot',''),40), v_free, v_ftype, v_date, case when v_priced then v_amount end, left(nullif(trim(coalesce(p->>'note','')),''),200))
  returning pay_token into v_token;

  update public.customers set total_orders = total_orders + 1 where phone = v_phone;
  select * into c from public.customers where phone = v_phone;
  return json_build_object('code', v_code, 'free_item', v_free, 'free_type', v_ftype, 'target', case when c.earned_big then 2 else 6 end, 'stamps', c.stamps, 'rewards', c.rewards_pending,
                           'amount', case when v_priced then v_amount end, 'pay_token', v_token, 'bulk', v_kg >= 6 and v_bulk > 0);
end $$;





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
           'upi_id', (select value from public.settings where key = 'upi_id'),
           'shop_phone', (select value from public.settings where key = 'shop_phone'))
    into r from public.orders o where o.code = p_code and o.pay_token = p_token;
  return r;
end $$;
grant execute on function public.order_payment(text, uuid) to anon, authenticated;
select 'TAMANNA_STEP13_OK' as result;
