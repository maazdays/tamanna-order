-- Step 12: referral eggs, actual weight refunds, weekly repeat orders.
alter table public.customers add column if not exists referred_by text;
alter table public.customers add column if not exists ref_done boolean not null default false;
alter table public.orders add column if not exists actual_kg numeric(6,2);
alter table public.orders add column if not exists refund_amount numeric(10,2);

create or replace function public.refund_flag() returns trigger
language plpgsql as $$
begin
  if new.status = 'cancelled' and old.status <> 'cancelled' and new.paid then
    new.refund_status := 'pending';
    new.refund_amount := coalesce(new.amount,0) - coalesce(new.cancel_fee,0);
  end if;
  return new;
end $$;

create or replace function public.on_order_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Kolkata')::date; c public.customers; tgt int;
begin
  if new.status = 'delivered' and old.status <> 'delivered' then
    new.delivered_at := coalesce(new.delivered_at, now());
    select * into c from public.customers where phone = new.phone for update;
    tgt := case when c.earned_big then 2 else 6 end;
    if c.last_stamp_day is null or c.last_stamp_day < d then
      if c.stamps + 1 >= tgt then
        if c.earned_big then
          update public.customers set stamps = 0, eggs_pending = eggs_pending + 1, last_stamp_day = d where phone = new.phone;
        else
          update public.customers set stamps = 0, rewards_pending = rewards_pending + 1, earned_big = true, last_stamp_day = d where phone = new.phone;
        end if;
      else
        update public.customers set stamps = stamps + 1, last_stamp_day = d where phone = new.phone;
      end if;
    end if;
    if new.free_item then
      update public.customers set rewards_used = rewards_used + 1 where phone = new.phone;
    end if;
    -- referral: first delivered order of a referred customer -> 1 free egg for both
    if c.referred_by is not null and not c.ref_done then
      update public.customers set eggs_pending = eggs_pending + 1, ref_done = true where phone = new.phone;
      update public.customers set eggs_pending = eggs_pending + 1 where phone = c.referred_by;
    end if;
  elsif new.status = 'cancelled' and old.status <> 'cancelled' then
    new.cancelled_at := now();
    if coalesce(new.cancel_fee, 0) > 0 then
      -- customer cancelled after paying: count goes back to 0, reward is lost
      update public.customers set stamps = 0 where phone = new.phone;
    elsif new.free_item then
      if new.free_type = 'egg' then
        update public.customers set eggs_pending = eggs_pending + 1 where phone = new.phone;
      else
        update public.customers set rewards_pending = rewards_pending + 1 where phone = new.phone;
      end if;
    end if;
  elsif new.status = 'confirmed' and old.status = 'new' then
    new.confirmed_at := now();
  elsif new.status = 'out_for_delivery' and old.status <> 'out_for_delivery' then
    new.picked_at := now();
  end if;
  return new;
end $$;

create or replace function public.place_order(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_phone text := right(regexp_replace(coalesce(p->>'phone',''),'\D','','g'),10);
  v_lat double precision := (p->>'lat')::double precision;
  v_lng double precision := (p->>'lng')::double precision;
  v_kg numeric := 0; v_item jsonb; v_free boolean := false; v_q numeric; v_rate numeric;
  v_amount numeric := 0; v_priced boolean := true;
  v_code text; v_open int; c public.customers; v_token uuid; v_ftype text; v_ref text;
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
    v_q := least(greatest(coalesce((v_item->>'kg')::numeric,0),0),20);
    v_kg := v_kg + v_q;
    v_rate := public.rate_of(v_item->>'id');
    if v_rate is null then v_priced := false; else v_amount := v_amount + v_q * v_rate; end if;
  end loop;
  if v_kg < 1 then raise exception 'Minimum order is 1 kg'; end if;
  if v_date < v_today or v_date > v_today + 1 then raise exception 'Invalid delivery date'; end if;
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

  insert into public.orders(code, phone, name, apartment, flat, address, lat, lng, near, items, total_kg, slot, free_item, free_type, delivery_date, amount)
  values (v_code, v_phone, left(trim(p->>'name'),60), left(p->>'apartment',80), left(p->>'flat',40),
          left(p->>'address',240), v_lat, v_lng, left(p->>'near',60), p->'items', v_kg,
          left(coalesce(p->>'slot',''),40), v_free, v_ftype, v_date, case when v_priced then v_amount end)
  returning pay_token into v_token;

  update public.customers set total_orders = total_orders + 1 where phone = v_phone;
  select * into c from public.customers where phone = v_phone;
  return json_build_object('code', v_code, 'free_item', v_free, 'free_type', v_ftype, 'target', case when c.earned_big then 2 else 6 end, 'stamps', c.stamps, 'rewards', c.rewards_pending,
                           'amount', case when v_priced then v_amount end, 'pay_token', v_token);
end $$;




-- weekly repeat: customer turns it on from their order's tracking page
create table if not exists public.weekly (
  phone text primary key,
  name text,
  weekday int not null,           -- 0 = Sunday … 6 = Saturday
  items jsonb not null,
  slot text,
  apartment text, flat text, address text, lat double precision, lng double precision, near text,
  active boolean not null default true,
  created_at timestamptz not null default now()
);
alter table public.weekly enable row level security;
grant select, update on public.weekly to authenticated;
drop policy if exists weekly_staff on public.weekly;
create policy weekly_staff on public.weekly for all to authenticated
  using (public.my_role() in ('owner','staff')) with check (public.my_role() in ('owner','staff'));

create or replace function public.weekly_set(p_code text, p_token uuid, p_on boolean) returns json
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = p_code and pay_token = p_token;
  if o.id is null then raise exception 'Order not found'; end if;
  if p_on then
    insert into public.weekly(phone, name, weekday, items, slot, apartment, flat, address, lat, lng, near, active)
    values (o.phone, o.name, extract(dow from o.delivery_date)::int, o.items, public.slot_key(o.slot),
            o.apartment, o.flat, o.address, o.lat, o.lng, o.near, true)
    on conflict (phone) do update set name = excluded.name, weekday = excluded.weekday, items = excluded.items,
      slot = excluded.slot, apartment = excluded.apartment, flat = excluded.flat, address = excluded.address,
      lat = excluded.lat, lng = excluded.lng, near = excluded.near, active = true;
  else
    update public.weekly set active = false where phone = o.phone;
  end if;
  return json_build_object('weekly', p_on, 'weekday', extract(dow from o.delivery_date)::int);
end $$;
grant execute on function public.weekly_set(text, uuid, boolean) to anon, authenticated;

create or replace function public.weekly_status(p_code text, p_token uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('on', coalesce(w.active,false), 'weekday', w.weekday)
  from public.orders o left join public.weekly w on w.phone = o.phone
  where o.code = p_code and o.pay_token = p_token
$$;
grant execute on function public.weekly_status(text, uuid) to anon, authenticated;
select 'TAMANNA_STEP12_OK' as result;
