-- Step 16: rider online/offline with shift timing, live location, order accept, auto-assign to online riders.
alter table public.staff add column if not exists online boolean not null default false;
alter table public.staff add column if not exists last_lat double precision;
alter table public.staff add column if not exists last_lng double precision;
alter table public.staff add column if not exists last_seen timestamptz;
alter table public.orders add column if not exists rider_accepted_at timestamptz;

create table if not exists public.rider_shifts (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.staff(user_id) on delete cascade,
  started_at timestamptz not null default now(),
  ended_at timestamptz,
  ended_by text
);
alter table public.rider_shifts enable row level security;
grant select on public.rider_shifts to authenticated;
drop policy if exists shifts_read on public.rider_shifts;
create policy shifts_read on public.rider_shifts for select to authenticated
  using (public.my_role() in ('owner','staff') or user_id = auth.uid());

-- rider (or the store for a rider) turns online / offline
create or replace function public.rider_set_online(p_on boolean, p_user uuid default null) returns json
language plpgsql security definer set search_path = public as $$
declare u uuid := coalesce(p_user, auth.uid()); me text := public.my_role();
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
  return json_build_object('online', p_on);
end $$;
grant execute on function public.rider_set_online(boolean, uuid) to authenticated;

-- rider location ping (every ~75 s while online)
create or replace function public.rider_ping(p_lat double precision, p_lng double precision) returns void
language plpgsql security definer set search_path = public as $$
begin
  update public.staff set last_lat = p_lat, last_lng = p_lng, last_seen = now() where user_id = auth.uid();
  update public.orders set rider_lat = p_lat, rider_lng = p_lng, rider_at = now()
   where partner_id = auth.uid() and status = 'out_for_delivery';
end $$;
grant execute on function public.rider_ping(double precision, double precision) to authenticated;

-- today's numbers for every rider (store) or for me (rider)
create or replace function public.rider_stats(p_day date default null) returns json
language sql stable security definer set search_path = public as $$
  with d as (select coalesce(p_day, (now() at time zone 'Asia/Kolkata')::date) as day),
  r as (select s.* from public.staff s where s.role in ('partner') and (public.my_role() in ('owner','staff') or s.user_id = auth.uid()))
  select coalesce(json_agg(json_build_object(
    'user_id', r.user_id, 'name', r.name, 'phone', r.phone, 'active', r.active, 'online', r.online,
    'last_lat', r.last_lat, 'last_lng', r.last_lng, 'last_seen', r.last_seen,
    'online_since', (select max(started_at) from public.rider_shifts x where x.user_id = r.user_id and x.ended_at is null),
    'online_min', (select coalesce(sum(extract(epoch from (least(coalesce(x.ended_at, now()), (d.day + 1)::timestamp at time zone 'Asia/Kolkata')
                     - greatest(x.started_at, d.day::timestamp at time zone 'Asia/Kolkata')))/60),0)::int
                   from public.rider_shifts x where x.user_id = r.user_id
                    and coalesce(x.ended_at, now()) > d.day::timestamp at time zone 'Asia/Kolkata'
                    and x.started_at < (d.day + 1)::timestamp at time zone 'Asia/Kolkata'),
    'delivered', (select count(*) from public.orders o where o.partner_id = r.user_id and o.status = 'delivered'
                   and (o.delivered_at at time zone 'Asia/Kolkata')::date = d.day),
    'avg_min', (select round(avg(extract(epoch from (o.delivered_at - o.picked_at))/60))::int from public.orders o
                 where o.partner_id = r.user_id and o.status = 'delivered' and o.picked_at is not null
                   and (o.delivered_at at time zone 'Asia/Kolkata')::date = d.day),
    'active_orders', (select count(*) from public.orders o where o.partner_id = r.user_id and o.status in ('confirmed','out_for_delivery'))
  ) order by r.online desc, r.name), '[]'::json)
  from r, d
$$;
grant execute on function public.rider_stats(date) to authenticated;

-- auto-assign only to riders who are online (store can still pick anyone by hand)
create or replace function public.auto_assign_partner() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'confirmed' and old.status = 'new' and new.partner_id is null then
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
select 'TAMANNA_STEP16_OK' as result;
