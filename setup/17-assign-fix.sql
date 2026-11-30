-- Step 17: assign waiting orders to a rider any time (confirm, item ready, or when a rider comes online).
create or replace function public.auto_assign_partner() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'confirmed' and new.partner_id is null
     and (old.status = 'new' or (new.ready and not coalesce(old.ready,false))) then
    select s.user_id into new.partner_id
      from public.staff s
     where s.role = 'partner' and s.active and s.online
     order by
       (select count(*) from public.orders x where x.partner_id = s.user_id and x.status in ('confirmed','out_for_delivery')
          and x.delivery_date = new.delivery_date and public.slot_key(x.slot) = public.slot_key(new.slot)) desc,
       (select count(*) from public.orders x where x.partner_id = s.user_id and x.status in ('confirmed','out_for_delivery')) asc,
       s.created_at
     limit 1;
  end if;
  if new.partner_id is distinct from old.partner_id then new.rider_accepted_at := null; end if;
  return new;
end $$;
drop trigger if exists order_auto_assign on public.orders;
create trigger order_auto_assign before update on public.orders
  for each row execute function public.auto_assign_partner();

create or replace function public.rider_set_online(p_on boolean, p_user uuid default null) returns json
language plpgsql security definer set search_path = public as $$
declare u uuid := coalesce(p_user, auth.uid()); me text := public.my_role(); n int := 0;
begin
  if p_user is not null and p_user <> auth.uid() and me not in ('owner','staff') then raise exception 'Not allowed'; end if;
  if not exists (select 1 from public.staff where user_id = u and active) then raise exception 'Not a team member'; end if;
  if p_on then
    if not exists (select 1 from public.rider_shifts where user_id = u and ended_at is null) then
      insert into public.rider_shifts(user_id) values (u);
    end if;
  else
    update public.rider_shifts set ended_at = now(), ended_by = case when p_user is not null and p_user <> auth.uid() then 'store' else 'rider' end
     where user_id = u and ended_at is null;
  end if;
  update public.staff set online = p_on where user_id = u;
  if p_on and exists (select 1 from public.staff where user_id = u and role = 'partner') then
    update public.orders set partner_id = u
     where status = 'confirmed' and partner_id is null
       and delivery_date >= (now() at time zone 'Asia/Kolkata')::date - 1;
    get diagnostics n = row_count;
  end if;
  return json_build_object('online', p_on, 'assigned', n);
end $$;
grant execute on function public.rider_set_online(boolean, uuid) to authenticated;
select 'TAMANNA_STEP17_OK' as result;
