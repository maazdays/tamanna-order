-- Step 11: customer cancel with fee resets loyalty count to 0; wording 'Item ready'.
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
    if coalesce(new.cancel_fee, 0) > 0 then
      -- customer cancelled after paying: loyalty count goes back to 0 (and a used free 500g is lost)
      update public.customers set stamps = 0 where phone = new.phone;
    elsif new.free_item then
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
    raise exception 'Item is already ready – this order cannot be cancelled';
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
  if o.ready or o.status not in ('new','confirmed') then raise exception 'Item is already ready – this order cannot be cancelled'; end if;
  v_fee := case when o.paid then least(19, coalesce(o.amount,0)) else 0 end;
  update public.orders set status = 'cancelled', cancel_reason = 'Cancelled by customer', cancel_fee = v_fee where id = o.id;
  return json_build_object('result','cancelled','fee', v_fee, 'refund', case when o.paid then o.amount - v_fee else 0 end);
end $$;
grant execute on function public.cancel_order(text, uuid) to anon, authenticated;

select 'TAMANNA_STEP11_OK' as result;
