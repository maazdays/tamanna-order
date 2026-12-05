-- Step 28: full product list, in/out of stock, ₹29 small-order fee, add-on rules, loyalty 500 g then 250 g.
-- "coming_soon" on public.prices now means OUT OF STOCK (shown greyed, cannot be ordered).

-- ---------- new products (start OUT OF STOCK until the owner turns them on and sets a rate) ----------
insert into public.prices(item_id, name, unit, descr, opts, sort, active, coming_soon) values
  ('c_breast','Chicken Breast Boneless','kg','Lean, soft fillet for grill, salad or sandwich',null,32,true,true),
  ('c_legbl','Chicken Leg Boneless','kg','Juicier than breast, best for kebab and tikka',null,34,true,true),
  ('c_wholeleg','Chicken Whole Leg','kg','Leg and thigh together, for roast or curry',null,52,true,true),
  ('lollipop','Chicken Lollipop','kg','Wings shaped into lollipops, just marinate and fry',null,57,true,true),
  ('c_liver','Chicken Liver & Gizzard','kg','Cleaned, for fry and pepper masala',null,70,true,true),
  ('c_soup','Chicken Soup Bones','kg','For soups and stock',null,75,true,true),
  ('mt_paya','Mutton Paya (trotters)','kg','Cleaned, for paya soup',null,250,true,true),
  ('mt_liver','Mutton Liver (Kaleji)','kg','Cleaned and ready to cook',null,255,true,true),
  ('mt_kidney','Mutton Kidney','kg','Cleaned and ready to cook',null,258,true,true),
  ('mt_brain','Mutton Brain','kg','Cleaned and ready to cook',null,260,true,true),
  ('mt_soup','Mutton Soup Bones','kg','For soups and stock',null,265,true,true)
on conflict (item_id) do nothing;

-- eggs: tray of 30 can be ordered alone; 1 egg and 12 eggs are add-ons; 6 eggs removed
update public.prices set active = false where item_id = 'egg_6';
update public.prices set descr = 'Full tray, farm fresh – can be ordered on its own' where item_id = 'egg_30';
update public.prices set descr = 'Add-on: add as many as you need' where item_id = 'egg_1';
update public.prices set descr = 'Add-on with your chicken or mutton' where item_id = 'egg_12';

-- ---------- settings ----------
insert into public.settings(key, value) values ('small_fee','29'), ('free_above','199')
  on conflict (key) do nothing;

alter table public.orders add column if not exists delivery_fee numeric(8,2) not null default 0;
alter table public.customers add column if not exists big_given int not null default 0;

-- ---------- place order ----------
create or replace function public.place_order(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_phone text := right(regexp_replace(coalesce(p->>'phone',''),'\D','','g'),10);
  v_lat double precision := (p->>'lat')::double precision;
  v_lng double precision := (p->>'lng')::double precision;
  v_kg numeric := 0; v_item jsonb; v_free boolean := false; v_q numeric; v_rate numeric;
  v_amount numeric := 0; v_priced boolean := true; v_meat_amt numeric := 0; v_fee numeric := 0;
  v_tray boolean := false; v_addon boolean := false; v_pr public.prices;
  v_code text; v_open int; c public.customers; v_token uuid; v_ftype text; v_ref text; v_unit text; v_kgp numeric := 0; v_bulk numeric; v_special date;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_date date := coalesce(nullif(p->>'date','')::date, (now() at time zone 'Asia/Kolkata')::date);
  v_small numeric := coalesce(nullif((select value from public.settings where key = 'small_fee'),'')::numeric, 0);
  v_above numeric := coalesce(nullif((select value from public.settings where key = 'free_above'),'')::numeric, 0);
begin
  perform public.expire_unpaid();
  if length(v_phone) <> 10 then raise exception 'Invalid phone'; end if;
  if coalesce(trim(p->>'name'),'') = '' then raise exception 'Name required'; end if;
  if v_lat is null or v_lng is null or not public.in_zone(v_lat, v_lng) then
    raise exception 'Outside delivery zone'; end if;
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 or jsonb_array_length(p->'items') > 12 then
    raise exception 'Invalid items'; end if;
  for v_item in select * from jsonb_array_elements(p->'items') loop
    select * into v_pr from public.prices where item_id = v_item->>'id';
    if v_pr.item_id is null or not v_pr.active or v_pr.coming_soon then
      raise exception 'Out of stock: %', coalesce(v_pr.name, v_item->>'id'); end if;
    v_unit := coalesce(v_pr.unit, 'kg');
    v_q := least(greatest(coalesce((v_item->>'kg')::numeric,0),0), case when v_unit = 'kg' then 50 else 10 end);
    if v_unit = 'kg' then v_kg := v_kg + v_q;
    elsif v_item->>'id' = 'egg_30' then v_tray := true;
    else v_addon := true; end if;
    v_rate := public.rate_of2(v_item->>'id', v_item->>'opt');
    if v_rate is null then v_priced := false;
    else
      v_amount := v_amount + v_q * v_rate;
      if v_unit = 'kg' then v_kgp := v_kgp + v_q; v_meat_amt := v_meat_amt + v_q * v_rate; end if;
    end if;
  end loop;
  -- at least 500 g of chicken or mutton, except an order with a tray of 30 eggs
  if v_kg < 0.5 then
    if v_addon then raise exception 'Eggs and masala need chicken or mutton in the order'; end if;
    if not v_tray then raise exception 'Minimum order is 500 g'; end if;
  end if;
  -- special booking: 6 kg or more gets a lower rate per kg
  v_bulk := coalesce(nullif((select value from public.settings where key = 'bulk_off'),'')::numeric, 0);
  if v_kg >= 6 and v_bulk > 0 then
    v_amount := greatest(v_amount - v_kgp * v_bulk, 0);
    v_meat_amt := greatest(v_meat_amt - v_kgp * v_bulk, 0);
  end if;
  -- small-order delivery fee: only chicken and mutton count towards free delivery
  if v_priced and v_small > 0 and v_meat_amt < v_above then
    v_fee := v_small; v_amount := v_amount + v_fee;
  end if;
  v_special := nullif((select value from public.settings where key = 'special_day'),'')::date;
  if not ((v_date between v_today and v_today + 1) or (v_special is not null and v_date = v_special and v_special >= v_today)) then
    raise exception 'Invalid delivery date'; end if;
  if (select count(*) from public.orders where delivery_date = v_date and status <> 'cancelled'
        and public.slot_key(slot) = public.slot_key(p->>'slot')) >= 27 then
    raise exception 'Slot full'; end if;

  select count(*) into v_open from public.orders
   where phone = v_phone and status in ('new','confirmed','out_for_delivery')
     and created_at > now() - interval '2 days';
  if v_open >= 3 then raise exception 'Too many open orders'; end if;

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
  v_ref := right(regexp_replace(coalesce(p->>'ref',''),'\D','','g'),10);
  if c.total_orders = 0 and c.referred_by is null and length(v_ref) = 10 and v_ref <> v_phone
     and exists (select 1 from public.customers where phone = v_ref and total_orders > 0) then
    update public.customers set referred_by = v_ref where phone = v_phone;
  end if;
  -- loyalty: the first card's big reward is 500 g, every later card gives 250 g
  if c.rewards_pending > 0 then
    v_free := true; v_ftype := case when coalesce(c.big_given,0) = 0 then '500g' else '250g' end;
    update public.customers set rewards_pending = rewards_pending - 1, big_given = coalesce(big_given,0) + 1 where phone = v_phone;
  elsif c.eggs_pending > 0 then
    v_free := true; v_ftype := 'egg';
    update public.customers set eggs_pending = eggs_pending - 1 where phone = v_phone;
  end if;

  v_code := 'T' || to_char(now() at time zone 'Asia/Kolkata','DDMM') || '-' || lpad((floor(random()*9000)+1000)::text,4,'0');

  insert into public.orders(code, phone, name, apartment, flat, address, lat, lng, near, items, total_kg, slot, free_item, free_type, delivery_date, amount, note, delivery_fee)
  values (v_code, v_phone, left(trim(p->>'name'),60), left(p->>'apartment',80), left(p->>'flat',40),
          left(p->>'address',240), v_lat, v_lng, left(p->>'near',60), p->'items', v_kg,
          left(coalesce(p->>'slot',''),40), v_free, v_ftype, v_date, case when v_priced then v_amount end,
          left(nullif(trim(coalesce(p->>'note','')),''),200), v_fee)
  returning pay_token into v_token;

  update public.customers set total_orders = total_orders + 1 where phone = v_phone;
  select * into c from public.customers where phone = v_phone;
  return json_build_object('code', v_code, 'free_item', v_free, 'free_type', v_ftype, 'target', 6, 'stamps', c.stamps, 'rewards', c.rewards_pending,
                           'amount', case when v_priced then v_amount end, 'pay_token', v_token, 'bulk', v_kg >= 6 and v_bulk > 0,
                           'delivery_fee', v_fee);
end $$;
grant execute on function public.place_order(jsonb) to anon, authenticated;

-- ---------- cancelling an order gives the reward back (and the 500 g stays for the next order) ----------
create or replace function public.on_order_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Kolkata')::date; c public.customers;
begin
  if new.status = 'delivered' and old.status <> 'delivered' then
    new.delivered_at := coalesce(new.delivered_at, now());
    select * into c from public.customers where phone = new.phone for update;
    if c.last_stamp_day is null or c.last_stamp_day < d then
      -- 6-step card: order 2 and 4 -> 1 egg FREE, order 6 -> curry cut FREE (500 g first card, then 250 g), then the card starts again
      if c.stamps + 1 >= 6 then
        update public.customers set stamps = 0, rewards_pending = rewards_pending + 1, earned_big = false, last_stamp_day = d where phone = new.phone;
      elsif (c.stamps + 1) % 2 = 0 then
        update public.customers set stamps = stamps + 1, eggs_pending = eggs_pending + 1, last_stamp_day = d where phone = new.phone;
      else
        update public.customers set stamps = stamps + 1, last_stamp_day = d where phone = new.phone;
      end if;
    end if;
    if new.free_item then
      update public.customers set rewards_used = rewards_used + 1 where phone = new.phone;
    end if;
    if c.referred_by is not null and not c.ref_done then
      update public.customers set eggs_pending = eggs_pending + 1, ref_done = true where phone = new.phone;
      update public.customers set eggs_pending = eggs_pending + 1 where phone = c.referred_by;
    end if;
  elsif new.status = 'cancelled' and old.status <> 'cancelled' then
    new.cancelled_at := now();
    if coalesce(new.cancel_fee, 0) > 0 then
      update public.customers set stamps = 0 where phone = new.phone;
    elsif new.free_item then
      if new.free_type = 'egg' then
        update public.customers set eggs_pending = eggs_pending + 1 where phone = new.phone;
      else
        update public.customers set rewards_pending = rewards_pending + 1, big_given = greatest(coalesce(big_given,0) - 1, 0) where phone = new.phone;
      end if;
    end if;
  elsif new.status = 'confirmed' and old.status = 'new' then
    new.confirmed_at := now();
  elsif new.status = 'out_for_delivery' and old.status <> 'out_for_delivery' then
    new.picked_at := now();
  end if;
  return new;
end $$;

create or replace function public.loyalty_status(p_phone text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('stamps', coalesce(c.stamps,0), 'target', 6,
    'rewards', coalesce(c.rewards_pending,0) + coalesce(c.eggs_pending,0),
    'big', case when coalesce(c.big_given,0) = 0 then '500g' else '250g' end,
    'reward', case when coalesce(c.rewards_pending,0) > 0 then (case when coalesce(c.big_given,0) = 0 then '500g' else '250g' end)
                   when coalesce(c.eggs_pending,0) > 0 then 'egg' end,
    'next', case when coalesce(c.stamps,0) + 1 >= 6 then (case when coalesce(c.big_given,0) = 0 then '500g' else '250g' end)
                 when (coalesce(c.stamps,0) + 1) % 2 = 0 then 'egg' else 'egg2' end)
  from (select 1) x left join public.customers c on c.phone = right(regexp_replace(p_phone,'\D','','g'),10)
$$;
grant execute on function public.loyalty_status(text) to anon, authenticated;

-- ---------- public info for the order page: fee rules ----------
create or replace function public.fee_rules() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'small_fee', coalesce(nullif((select value from public.settings where key = 'small_fee'),'')::numeric, 0),
    'free_above', coalesce(nullif((select value from public.settings where key = 'free_above'),'')::numeric, 0))
$$;
grant execute on function public.fee_rules() to anon, authenticated;

-- ---------- tracking page also shows the delivery fee ----------
create or replace function public.order_payment(p_code text, p_token uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.expire_unpaid();
  select jsonb_build_object('code', o.code, 'name', o.name, 'amount', o.amount, 'status', o.status, 'paid', o.paid,
           'slot', o.slot, 'cancel_reason', o.cancel_reason, 'created_at', o.created_at, 'ready', o.ready,
           'cancel_fee', o.cancel_fee, 'refund_status', o.refund_status, 'free_item', o.free_item,
           'items', o.items, 'delivery_fee', o.delivery_fee, 'free_type', o.free_type, 'total_kg', o.total_kg, 'note', o.note, 'lat', o.lat, 'lng', o.lng,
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

select 'TAMANNA_STEP28_OK' as result;
