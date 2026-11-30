-- Step 10: "chicken ready" lock, ₹19 customer cancel fee (paid orders), customer self-cancel.
alter table public.orders add column if not exists ready boolean not null default false;
alter table public.orders add column if not exists ready_at timestamptz;
alter table public.orders add column if not exists cancel_fee numeric(8,2);

create or replace function public.on_order_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Kolkata')::date; c public.customers;
begin
  if new.status = 'delivered' and old.status <> 'delivered' then
    new.delivered_at := coalesce(new.delivered_at, now());
    select * into c from public.customers where phone = new.phone for update;
    if not new.free_item and (c.last_stamp_day is null or c.last_stamp_day < d) then
      if c.stamps + 1 >= 6 then
        update public.customers set stamps = 0, rewards_pending = rewards_pending + 1, last_stamp_day = d where phone = new.phone;
      else
        update public.customers set stamps = stamps + 1, last_stamp_day = d where phone = new.phone;
      end if;
    end if;
    if new.free_item then
      update public.customers set rewards_used = rewards_used + 1 where phone = new.phone;
    end if;
  elsif new.status = 'cancelled' and old.status <> 'cancelled' then
    new.cancelled_at := now();
    -- free 500g comes back only if the customer was not charged a cancel fee
    if new.free_item and coalesce(new.cancel_fee, 0) = 0 then
      update public.customers set rewards_pending = rewards_pending + 1 where phone = new.phone;
    end if;
  elsif new.status = 'confirmed' and old.status = 'new' then
    new.confirmed_at := now();
  elsif new.status = 'out_for_delivery' and old.status <> 'out_for_delivery' then
    new.picked_at := now();
  end if;
  return new;
end $$;


create or replace function public.block_late_cancel() returns trigger
language plpgsql as $$
begin
  if new.status = 'cancelled' and old.status <> 'cancelled'
     and (old.ready or old.status in ('out_for_delivery','delivered')) then
    raise exception 'Chicken is already ready – this order cannot be cancelled';
  end if;
  if new.ready and not old.ready then new.ready_at := now(); end if;
  return new;
end $$;
drop trigger if exists order_block_late_cancel on public.orders;
create trigger order_block_late_cancel before update on public.orders
  for each row execute function public.block_late_cancel();

create or replace function public.cancel_order(p_code text, p_token uuid) returns json
language plpgsql security definer set search_path = public as $$
declare o public.orders; v_fee numeric;
begin
  select * into o from public.orders where code = p_code and pay_token = p_token for update;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status = 'cancelled' then return json_build_object('result','already cancelled'); end if;
  if o.ready or o.status not in ('new','confirmed') then raise exception 'Chicken is already ready – this order cannot be cancelled'; end if;
  v_fee := case when o.paid then least(19, coalesce(o.amount,0)) else 0 end;
  update public.orders set status = 'cancelled', cancel_reason = 'Cancelled by customer', cancel_fee = v_fee where id = o.id;
  return json_build_object('result','cancelled','fee', v_fee, 'refund', case when o.paid then o.amount - v_fee else 0 end);
end $$;
grant execute on function public.cancel_order(text, uuid) to anon, authenticated;

create or replace function public.order_payment(p_code text, p_token uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb;
begin
  perform public.expire_unpaid();
  select jsonb_build_object('code', o.code, 'name', o.name, 'amount', o.amount, 'status', o.status, 'paid', o.paid,
           'slot', o.slot, 'cancel_reason', o.cancel_reason, 'created_at', o.created_at, 'ready', o.ready,
           'cancel_fee', o.cancel_fee, 'refund_status', o.refund_status, 'free_item', o.free_item,
           'upi_id', (select value from public.settings where key = 'upi_id'),
           'shop_phone', (select value from public.settings where key = 'shop_phone'))
    into r from public.orders o where o.code = p_code and o.pay_token = p_token;
  return r;
end $$;
grant execute on function public.order_payment(text, uuid) to anon, authenticated;
select 'TAMANNA_STEP10_OK' as result;
