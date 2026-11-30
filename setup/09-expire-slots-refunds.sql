-- Step 9: unpaid orders cancel after 6 minutes, slot capacity (25 shown full, 27 hard stop),
-- refund tracking, and slot grouping that ignores the "Today/Tomorrow (date)" prefix.
alter table public.orders add column if not exists cancel_reason text;
alter table public.orders add column if not exists refund_status text;
alter table public.orders add column if not exists refunded_at timestamptz;

create or replace function public.slot_key(t text) returns text
language sql immutable as $$ select trim(regexp_replace(coalesce(t,''), '^.*\)\s*', '')) $$;

create or replace function public.expire_unpaid() returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  update public.orders set status = 'cancelled', cancel_reason = 'Payment not received in 6 minutes'
   where status = 'new' and not paid and amount is not null and created_at < now() - interval '6 minutes';
  get diagnostics n = row_count;
  return n;
end $$;
grant execute on function public.expire_unpaid() to anon, authenticated;

create or replace function public.slot_counts(p_date date) returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(k, n), '{}'::json) from (
    select public.slot_key(slot) k, count(*) n from public.orders
     where delivery_date = p_date and status <> 'cancelled' group by 1) x
$$;
grant execute on function public.slot_counts(date) to anon, authenticated;

-- paid order cancelled -> refund pending
create or replace function public.refund_flag() returns trigger
language plpgsql as $$
begin
  if new.status = 'cancelled' and old.status <> 'cancelled' and new.paid and new.refund_status is null then
    new.refund_status := 'pending';
  end if;
  return new;
end $$;
drop trigger if exists order_refund_flag on public.orders;
create trigger order_refund_flag before update of status on public.orders
  for each row execute function public.refund_flag();

-- auto-assign: group by slot time, not by its "Today/Tomorrow" wording
create or replace function public.auto_assign_partner() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'confirmed' and old.status = 'new' and new.partner_id is null then
    select s.user_id into new.partner_id
      from public.staff s
     where s.role = 'partner' and s.active
     order by
       (select count(*) from public.orders x where x.partner_id = s.user_id and x.status in ('confirmed','out_for_delivery')
          and x.delivery_date = new.delivery_date and public.slot_key(x.slot) = public.slot_key(new.slot)) desc,
       (select count(*) from public.orders x where x.partner_id = s.user_id and x.status in ('confirmed','out_for_delivery')) asc,
       s.created_at
     limit 1;
  end if;
  return new;
end $$;

create or replace function public.order_payment(p_code text, p_token uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.expire_unpaid();
  select jsonb_build_object('code', o.code, 'name', o.name, 'amount', o.amount, 'status', o.status, 'paid', o.paid,
           'slot', o.slot, 'cancel_reason', o.cancel_reason, 'created_at', o.created_at,
           'upi_id', (select value from public.settings where key = 'upi_id'),
           'shop_phone', (select value from public.settings where key = 'shop_phone'))
    into r from public.orders o where o.code = p_code and o.pay_token = p_token;
  return r;
end $$;
grant execute on function public.order_payment(text, uuid) to anon, authenticated;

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


-- payment that arrives just after the 6-minute cancel brings the order back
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
        if o.free_item then update public.customers set rewards_pending = greatest(rewards_pending - 1, 0) where phone = o.phone; end if;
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
select 'TAMANNA_STEP9_OK' as result;
