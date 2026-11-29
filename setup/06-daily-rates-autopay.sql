-- Step 6: daily per-kg rates set by owner/manager (expire at 10 PM IST), automatic order total,
-- and automatic "paid" when the shop phone forwards the UPI payment notification.

-- ---------- daily rates ----------
create table if not exists public.prices (
  item_id text primary key,
  name text not null,
  price numeric(8,2),
  set_on date,
  updated_at timestamptz not null default now()
);
insert into public.prices(item_id, name) values
  ('curry','Chicken Curry Cut'),('biryani','Chicken Biryani Cut'),('boneless','Chicken Boneless'),
  ('legs','Chicken Drumsticks / Legs'),('whole','Whole Chicken (skinless)'),('mutton','Mutton')
on conflict (item_id) do nothing;
alter table public.prices enable row level security;
grant select, update on public.prices to authenticated;
drop policy if exists prices_staff on public.prices;
create policy prices_staff on public.prices for all to authenticated
  using (public.my_role() in ('owner','staff')) with check (public.my_role() in ('owner','staff'));

-- a rate counts only if it was set today and it is before 10 PM IST
create or replace function public.rate_of(p_item text) returns numeric
language sql stable security definer set search_path = public as $$
  select price from public.prices
   where item_id = p_item and price > 0
     and set_on = (now() at time zone 'Asia/Kolkata')::date
     and extract(hour from (now() at time zone 'Asia/Kolkata')) < 22
$$;

create or replace function public.today_prices() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(item_id, public.rate_of(item_id)) filter (where public.rate_of(item_id) is not null), '{}'::json)
  from public.prices
$$;
grant execute on function public.today_prices() to anon, authenticated;

-- ---------- orders: amount worked out at order time ----------
alter table public.orders add column if not exists paid_at timestamptz;

create or replace function public.place_order(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_phone text := right(regexp_replace(coalesce(p->>'phone',''),'\D','','g'),10);
  v_lat double precision := (p->>'lat')::double precision;
  v_lng double precision := (p->>'lng')::double precision;
  v_kg numeric := 0; v_item jsonb; v_free boolean := false; v_q numeric; v_rate numeric;
  v_amount numeric := 0; v_priced boolean := true;
  v_code text; v_open int; c public.customers; v_token uuid;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_date date := coalesce(nullif(p->>'date','')::date, (now() at time zone 'Asia/Kolkata')::date);
begin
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
  if c.rewards_pending > 0 then
    v_free := true;
    update public.customers set rewards_pending = rewards_pending - 1 where phone = v_phone;
  end if;

  v_code := 'T' || to_char(now() at time zone 'Asia/Kolkata','DDMM') || '-' || lpad((floor(random()*9000)+1000)::text,4,'0');

  insert into public.orders(code, phone, name, apartment, flat, address, lat, lng, near, items, total_kg, slot, free_item, delivery_date, amount)
  values (v_code, v_phone, left(trim(p->>'name'),60), left(p->>'apartment',80), left(p->>'flat',40),
          left(p->>'address',240), v_lat, v_lng, left(p->>'near',60), p->'items', v_kg,
          left(coalesce(p->>'slot',''),40), v_free, v_date, case when v_priced then v_amount end)
  returning pay_token into v_token;

  update public.customers set total_orders = total_orders + 1 where phone = v_phone;
  select * into c from public.customers where phone = v_phone;
  return json_build_object('code', v_code, 'free_item', v_free, 'stamps', c.stamps, 'rewards', c.rewards_pending,
                           'amount', case when v_priced then v_amount end, 'pay_token', v_token);
end $$;

-- ---------- automatic payment check ----------
insert into public.settings(key, value) values ('pay_secret', '') on conflict (key) do nothing;

create table if not exists public.payment_log (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  text text,
  amount numeric(10,2),
  order_code text,
  result text
);
alter table public.payment_log enable row level security;
grant select on public.payment_log to authenticated;
drop policy if exists paylog_staff on public.payment_log;
create policy paylog_staff on public.payment_log for select to authenticated using (public.my_role() in ('owner','staff'));

-- Called by the shop phone (MacroDroid) with the text of a "payment received" notification or SMS.
create or replace function public.payment_received(p_secret text, p_text text) returns text
language plpgsql security definer set search_path = public as $$
declare
  v_secret text := (select value from public.settings where key = 'pay_secret');
  v_amt numeric; v_code text; v_ids bigint[]; v_res text; v_found text;
begin
  if coalesce(v_secret,'') = '' or p_secret is distinct from v_secret then return 'denied'; end if;
  p_text := left(coalesce(p_text,''), 500);
  v_amt := nullif(replace(substring(p_text from '(?:₹|Rs\.?|INR)\s*([0-9,]+(?:\.[0-9]{1,2})?)'), ',', ''), '')::numeric;
  v_code := substring(p_text from '(T[0-9]{4}-[0-9]{4})');

  if v_amt is null then v_res := 'no amount';
  elsif p_text !~* '(received|credited|paid you|added to)' or p_text ~* '(debited|sent to|paid to)' then v_res := 'not an incoming payment';
  else
    select array_agg(id) into v_ids from public.orders
     where not paid and status <> 'cancelled' and amount = v_amt
       and created_at > now() - interval '2 days'
       and (v_code is null or code = v_code);
    if v_ids is null then v_res := 'no matching order';
    elsif array_length(v_ids,1) > 1 then v_res := 'more than one order with this amount';
    else
      update public.orders set paid = true, paid_at = now() where id = v_ids[1] returning code into v_found;
      v_res := 'paid';
    end if;
  end if;

  insert into public.payment_log(text, amount, order_code, result) values (p_text, v_amt, coalesce(v_found, v_code), v_res);
  return v_res || coalesce(' ' || v_found, '');
end $$;
revoke all on function public.payment_received(text, text) from public;
grant execute on function public.payment_received(text, text) to anon, authenticated;

select 'TAMANNA_STEP6_OK' as result;
