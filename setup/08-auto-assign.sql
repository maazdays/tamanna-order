-- Step 8: when an order is confirmed and no partner is chosen, assign a delivery partner automatically.
-- Orders in the same day + slot go to the same partner (one route); otherwise the partner with the fewest open orders.
create or replace function public.auto_assign_partner() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'confirmed' and old.status = 'new' and new.partner_id is null then
    select s.user_id into new.partner_id
      from public.staff s
     where s.role = 'partner' and s.active
     order by
       (select count(*) from public.orders x where x.partner_id = s.user_id and x.status in ('confirmed','out_for_delivery')
          and x.delivery_date = new.delivery_date and x.slot = new.slot) desc,
       (select count(*) from public.orders x where x.partner_id = s.user_id and x.status in ('confirmed','out_for_delivery')) asc,
       s.created_at
     limit 1;
  end if;
  return new;
end $$;
drop trigger if exists order_auto_assign on public.orders;
create trigger order_auto_assign before update of status on public.orders
  for each row execute function public.auto_assign_partner();
select 'TAMANNA_STEP8_OK' as result;
