-- Step 31: security fixes from the 2 Jan 2027 audit. Run once in the Supabase SQL editor.
-- Safe to run again. Does not change any prices, orders or customer data.

-- 1) CRITICAL: approve_staff let a non-staff caller through.
--    my_role() is NULL for anyone who is not staff, and "NULL <> 'owner'" is not true,
--    so the owner check was skipped: anyone who signed up could make themselves staff
--    and then read every customer's name, phone and address.
create or replace function public.approve_staff(p_user uuid, p_role text, p_name text, p_phone text)
returns void language plpgsql security definer set search_path to 'public' as $$
begin
  if coalesce(public.my_role(), '') <> 'owner' then raise exception 'Only owner'; end if;
  if p_role not in ('staff','partner') then raise exception 'Bad role'; end if;
  insert into public.staff(user_id, name, phone, role) values (p_user, p_name, p_phone, p_role)
  on conflict (user_id) do update set name = excluded.name, phone = excluded.phone, role = excluded.role, active = true;
  delete from public.staff_requests where user_id = p_user;
end $$;

-- 2) rider_set_online: same NULL problem let a logged-out caller switch any rider online/offline.
create or replace function public.rider_set_online(p_on boolean, p_user uuid default null)
returns json language plpgsql security definer set search_path to 'public' as $$
declare u uuid := coalesce(p_user, auth.uid()); me text := coalesce(public.my_role(), ''); n int := 0;
begin
  if auth.uid() is null then raise exception 'Not allowed'; end if;
  if p_user is not null and p_user <> auth.uid() and me not in ('owner','staff') then raise exception 'Not allowed'; end if;
  if not exists (select 1 from public.staff where user_id = u and active) then raise exception 'Not a team member'; end if;
  if p_on then
    if not exists (select 1 from public.rider_shifts where user_id = u and ended_at is null) then
      insert into public.rider_shifts(user_id) values (u);
    end if;
  else
    update public.rider_shifts set ended_at = now(),
      ended_by = case when p_user is not null and p_user <> auth.uid() then 'store' else 'rider' end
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

-- 3) Staff-only functions should not be callable by logged-out visitors at all.
revoke execute on function public.approve_staff(uuid, text, text, text) from anon, public;
revoke execute on function public.rider_set_online(boolean, uuid) from anon, public;
revoke execute on function public.rider_ping(double precision, double precision) from anon, public;
revoke execute on function public.rider_stats(date) from anon, public;
revoke execute on function public.claim_owner() from anon, public;
grant execute on function public.approve_staff(uuid, text, text, text) to authenticated;
grant execute on function public.rider_set_online(boolean, uuid) to authenticated;
grant execute on function public.rider_ping(double precision, double precision) to authenticated;
grant execute on function public.rider_stats(date) to authenticated;
grant execute on function public.claim_owner() to authenticated;

-- 4) A delivery partner may update their own orders (status, photo, times),
--    but must never change the money or what was ordered.
create or replace function public.guard_partner_order_edit()
returns trigger language plpgsql security definer set search_path to 'public' as $$
begin
  if coalesce(public.my_role(), '') = 'partner' and (
       new.amount is distinct from old.amount or new.paid is distinct from old.paid
    or new.items is distinct from old.items or new.phone is distinct from old.phone
    or new.delivery_fee is distinct from old.delivery_fee) then
    raise exception 'Delivery partners cannot change amount, payment or items';
  end if;
  return new;
end $$;
drop trigger if exists trg_guard_partner_order_edit on public.orders;
create trigger trg_guard_partner_order_edit before update on public.orders
for each row execute function public.guard_partner_order_edit();

select 'security fixes applied' as result;
