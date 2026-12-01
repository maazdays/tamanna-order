-- Step 21: loyalty card – every 2nd order 1 egg FREE, every 6th order 500g chicken curry cut FREE (card repeats).
update public.customers set earned_big = false;  -- place_order reports target 6 for everyone

create or replace function public.on_order_status() returns trigger
language plpgsql security definer set search_path = public as $$
declare d date := (now() at time zone 'Asia/Kolkata')::date; c public.customers; tgt int;
begin
  if new.status = 'delivered' and old.status <> 'delivered' then
    new.delivered_at := coalesce(new.delivered_at, now());
    select * into c from public.customers where phone = new.phone for update;
    if c.last_stamp_day is null or c.last_stamp_day < d then
      -- 6-step card: order 2 and 4 -> 1 egg FREE, order 6 -> 500g curry cut FREE, then the card starts again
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

create or replace function public.loyalty_status(p_phone text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('stamps', coalesce(c.stamps,0), 'target', 6,
    'rewards', coalesce(c.rewards_pending,0) + coalesce(c.eggs_pending,0),
    'reward', case when coalesce(c.rewards_pending,0) > 0 then '500g' when coalesce(c.eggs_pending,0) > 0 then 'egg' end,
    'next', case when coalesce(c.stamps,0) + 1 >= 6 then '500g' when (coalesce(c.stamps,0) + 1) % 2 = 0 then 'egg' else 'egg2' end)
  from (select 1) x left join public.customers c on c.phone = right(regexp_replace(p_phone,'\D','','g'),10)
$$;
grant execute on function public.loyalty_status(text) to anon, authenticated;
select 'TAMANNA_STEP21_OK' as result;
