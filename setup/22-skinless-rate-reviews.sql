-- Step 22: separate Skinless rate per item, customer reviews and suggestions.
alter table public.prices add column if not exists price2 numeric(10,2);  -- skinless rate (blank = same as with-skin rate)

create or replace function public.rate_of2(p_item text, p_opt text) returns numeric
language sql stable security definer set search_path = public as $$
  select case when coalesce(p_opt,'') ilike 'skinless%'
              then coalesce((select price2 from public.prices where item_id = p_item and price2 > 0), public.rate_of(p_item))
              else public.rate_of(p_item) end
$$;

create or replace function public.catalog() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', item_id, 'name', name, 'descr', descr, 'unit', unit, 'opts', opts,
           'emoji', emoji, 'img', img, 'off', coming_soon, 'price', public.rate_of(item_id),
           'price2', case when price2 > 0 then price2 end) order by sort, name), '[]'::json)
  from public.prices where active
$$;
grant execute on function public.catalog() to anon, authenticated;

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
    v_rate := public.rate_of2(v_item->>'id', v_item->>'opt');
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
grant execute on function public.place_order(jsonb) to anon, authenticated;

-- ---------- reviews & suggestions ----------
create table if not exists public.feedback (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  order_code text,
  phone text,
  name text,
  rating int check (rating between 1 and 5),
  kind text not null default 'review',   -- review | suggestion
  message text,
  seen boolean not null default false
);
alter table public.feedback enable row level security;
drop policy if exists feedback_staff_read on public.feedback;
create policy feedback_staff_read on public.feedback for select to authenticated using (public.my_role() in ('owner','staff','manager'));
drop policy if exists feedback_staff_update on public.feedback;
create policy feedback_staff_update on public.feedback for update to authenticated using (public.my_role() in ('owner','staff','manager'));
create unique index if not exists feedback_one_review_per_order on public.feedback(order_code) where kind = 'review';

-- review after delivery: only the customer who has the order link (code + token) can rate it, once
create or replace function public.submit_review(p_code text, p_token uuid, p_rating int, p_text text) returns json
language plpgsql security definer set search_path = public as $$
declare o public.orders;
begin
  select * into o from public.orders where code = p_code and pay_token = p_token;
  if o.id is null then raise exception 'Order not found'; end if;
  if p_rating is null or p_rating < 1 or p_rating > 5 then raise exception 'Please choose 1 to 5 stars'; end if;
  insert into public.feedback(order_code, phone, name, rating, kind, message)
    values (o.code, o.phone, o.name, p_rating, 'review', left(nullif(trim(coalesce(p_text,'')),''),500))
  on conflict (order_code) where kind = 'review' do update set rating = excluded.rating, message = excluded.message, created_at = now(), seen = false;
  return json_build_object('ok', true);
end $$;
grant execute on function public.submit_review(text, uuid, int, text) to anon, authenticated;

-- suggestion box: anyone can suggest an item or idea (max 5 per phone per day)
create or replace function public.submit_suggestion(p_phone text, p_name text, p_text text) returns json
language plpgsql security definer set search_path = public as $$
declare ph text := right(regexp_replace(coalesce(p_phone,''),'\D','','g'),10); msg text := left(nullif(trim(coalesce(p_text,'')),''),500);
begin
  if msg is null then raise exception 'Please write your suggestion'; end if;
  if length(ph) = 10 and (select count(*) from public.feedback where phone = ph and kind = 'suggestion' and created_at > now() - interval '1 day') >= 5 then
    raise exception 'Thank you! We already got your suggestions today.';
  end if;
  insert into public.feedback(phone, name, kind, message) values (nullif(ph,''), left(nullif(trim(coalesce(p_name,'')),''),60), 'suggestion', msg);
  return json_build_object('ok', true);
end $$;
grant execute on function public.submit_suggestion(text, text, text) to anon, authenticated;

-- public rating shown on the home page once there are at least 5 reviews
create or replace function public.public_rating() returns json
language sql stable security definer set search_path = public as $$
  select case when count(*) >= 5 then json_build_object('avg', round(avg(rating)::numeric, 1), 'count', count(*)) end
  from public.feedback where kind = 'review' and rating is not null
$$;
grant execute on function public.public_rating() to anon, authenticated;

-- did this order already get a review? (pay page asks only once)
create or replace function public.order_review(p_code text, p_token uuid) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('rating', f.rating, 'message', f.message)
  from public.orders o join public.feedback f on f.order_code = o.code and f.kind = 'review'
  where o.code = p_code and o.pay_token = p_token
$$;
grant execute on function public.order_review(text, uuid) to anon, authenticated;

select 'TAMANNA_STEP22_OK' as result;
