-- Step 11: loyalty v2 – 500g curry cut FREE once (after 6 orders), then 1 egg FREE every 2 orders.
-- Customer cancel (with fee) resets the count to 0 and loses the reward.
alter table public.customers add column if not exists earned_big boolean not null default false;
alter table public.customers add column if not exists eggs_pending int not null default 0;
alter table public.orders add column if not exists free_type text;

create or replace function public.loyalty_status(p_phone text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('stamps', coalesce(c.stamps,0),
    'target', case when coalesce(c.earned_big,false) then 2 else 6 end,
    'rewards', coalesce(c.rewards_pending,0) + coalesce(c.eggs_pending,0),
    'reward', case when coalesce(c.rewards_pending,0) > 0 then '500g' when coalesce(c.eggs_pending,0) > 0 then 'egg' end,
    'next', case when coalesce(c.earned_big,false) then 'egg' else '500g' end)
  from (select 1) x left join public.customers c on c.phone = right(regexp_replace(p_phone,'\D','','g'),10)
$$;
grant execute on function public.loyalty_status(text) to anon, authenticated;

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
  v_code text; v_open int; c public.customers; v_token uuid; v_ftype text;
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



drop function if exists public.payment_received(text, text);
create or replace function public.payment_received(p_secret text, p_text text) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_secret text := (select value from public.settings where key = 'pay_secret');
  v_amt numeric; v_code text; v_ids bigint[]; v_res text; o public.orders;
begin
  if coalesce(v_secret,'') = '' or p_secret is distinct from v_secret then return json_build_object('result','denied'); end if;
  p_text := left(coalesce(p_text,''), 500);
  v_amt := nullif(replace(substring(p_text from '(?:₹|Rs\.?|INR)\s*([0-9,]+(?:\.[0-9]{1,2})?)'), ',', ''), '')::numeric;
  v_code := substring(p_text from '(T[0-9]{4}-[0-9]{4})');

  if v_amt is null then v_res := 'no amount';
  elsif p_text !~* '(received|credited|paid you|added to)' or p_text ~* '(debited|sent to|paid to)' then v_res := 'not an incoming payment';
  else
    select array_agg(id) into v_ids from public.orders
     where not paid and amount = v_amt and created_at > now() - interval '2 days'
       and (status <> 'cancelled' or (cancel_reason like 'Payment not received%' and created_at > now() - interval '1 hour'))
       and (v_code is null or code = v_code);
    if v_ids is null then v_res := 'no matching order';
    elsif array_length(v_ids,1) > 1 then v_res := 'more than one order with this amount';
    else
      select * into o from public.orders where id = v_ids[1];
      if o.status = 'cancelled' then
        update public.orders set status = 'new', cancel_reason = null, cancelled_at = null where id = o.id;
        if o.free_item and o.free_type = 'egg' then update public.customers set eggs_pending = greatest(eggs_pending - 1, 0) where phone = o.phone;
        elsif o.free_item then update public.customers set rewards_pending = greatest(rewards_pending - 1, 0) where phone = o.phone; end if;
      end if;
      update public.orders set paid = true, paid_at = now() where id = o.id returning * into o;
      v_res := 'paid';
    end if;
  end if;

  insert into public.payment_log(text, amount, order_code, result) values (p_text, v_amt, coalesce(o.code, v_code), v_res);
  if v_res <> 'paid' then return json_build_object('result', v_res); end if;
  return json_build_object('result','paid','code',o.code,'amount',o.amount,'phone',o.phone,
    'sms','TCM Fresh: Payment of Rs ' || o.amount || ' received for order ' || o.code || '. Thank you! Delivery: ' || o.slot ||
          '. Track: https://maazdays.github.io/tamanna-order/pay/?o=' || o.code || '&t=' || o.pay_token);
end $$;
revoke all on function public.payment_received(text, text) from public;
grant execute on function public.payment_received(text, text) to anon, authenticated;
select 'TAMANNA_STEP11_OK' as result;
