-- Tamanna Chicken & Mutton Center — Step 1: orders, customers, loyalty
-- Safe to run once on a fresh project.

-- ---------- tables ----------
create table if not exists public.staff (
  user_id uuid primary key references auth.users(id) on delete cascade,
  name text not null,
  phone text,
  role text not null check (role in ('owner','staff','partner')),
  active boolean not null default true,
  created_at timestamptz not null default now()
);

create table if not exists public.customers (
  phone text primary key,
  name text,
  stamps int not null default 0,            -- counted order-days since last reward (0..5)
  rewards_pending int not null default 0,   -- free 500g curry cut waiting to be used
  rewards_used int not null default 0,
  last_stamp_day date,
  total_orders int not null default 0,
  created_at timestamptz not null default now()
);

create table if not exists public.orders (
  id bigint generated always as identity primary key,
  code text unique not null,
  created_at timestamptz not null default now(),
  phone text not null references public.customers(phone),
  name text not null,
  apartment text,
  flat text,
  address text,
  lat double precision not null,
  lng double precision not null,
  near text,
  items jsonb not null,
  total_kg numeric(6,2) not null,
  slot text not null,
  free_item boolean not null default false,
  status text not null default 'new'
    check (status in ('new','confirmed','out_for_delivery','delivered','cancelled')),
  partner_id uuid references public.staff(user_id),
  confirmed_at timestamptz,
  picked_at timestamptz,
  delivered_at timestamptz,
  cancelled_at timestamptz,
  photo_path text,
  note text
);
create index if not exists orders_status_idx on public.orders(status, created_at desc);
create index if not exists orders_phone_idx on public.orders(phone, created_at desc);

alter table public.staff enable row level security;
alter table public.customers enable row level security;
alter table public.orders enable row level security;

-- ---------- helpers ----------
create or replace function public.my_role() returns text
language sql stable security definer set search_path = public as $$
  select role from public.staff where user_id = auth.uid() and active
$$;

create or replace function public.in_zone(p_lat double precision, p_lng double precision) returns boolean
language plpgsql immutable as $$
declare
  z double precision[][] := array[
    [77.698684,12.943511],[77.697115,12.940915],[77.694675,12.937799],[77.691539,12.935722],
    [77.688053,12.933298],[77.684916,12.929836],[77.684568,12.927067],[77.683871,12.92222],
    [77.683871,12.918066],[77.685962,12.917027],[77.68875,12.914257],[77.696767,12.915296],
    [77.703737,12.914257],[77.705131,12.917719],[77.706525,12.92222],[77.707397,12.925336],
    [77.711405,12.925682],[77.713148,12.926374],[77.715065,12.92949],[77.712102,12.933645],
    [77.711928,12.936068],[77.712799,12.940223],[77.705828,12.940223],[77.700949,12.941261]];
  n int := array_length(z,1); i int; j int := n; c boolean := false;
begin
  for i in 1..n loop
    if ((z[i][2] > p_lat) <> (z[j][2] > p_lat)) and
       (p_lng < (z[j][1]-z[i][1]) * (p_lat - z[i][2]) / (z[j][2]-z[i][2]) + z[i][1]) then
      c := not c;
    end if;
    j := i;
  end loop;
  return c;
end $$;

-- ---------- customer-facing functions (no login needed) ----------
-- Loyalty progress for a phone number (only counts, no personal data)
create or replace function public.loyalty_status(p_phone text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('stamps', coalesce(c.stamps,0), 'rewards', coalesce(c.rewards_pending,0))
  from (select 1) x left join public.customers c on c.phone = right(regexp_replace(p_phone,'\D','','g'),10)
$$;

-- Place an order: validates, stores, reserves a pending free item if any
create or replace function public.place_order(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_phone text := right(regexp_replace(coalesce(p->>'phone',''),'\D','','g'),10);
  v_lat double precision := (p->>'lat')::double precision;
  v_lng double precision := (p->>'lng')::double precision;
  v_kg numeric := 0; v_item jsonb; v_free boolean := false;
  v_code text; v_open int; c public.customers;
begin
  if length(v_phone) <> 10 then raise exception 'Invalid phone'; end if;
  if coalesce(trim(p->>'name'),'') = '' then raise exception 'Name required'; end if;
  if v_lat is null or v_lng is null or not public.in_zone(v_lat, v_lng) then
    raise exception 'Outside delivery zone'; end if;
  if jsonb_typeof(p->'items') <> 'array' or jsonb_array_length(p->'items') = 0 or jsonb_array_length(p->'items') > 10 then
    raise exception 'Invalid items'; end if;
  for v_item in select * from jsonb_array_elements(p->'items') loop
    v_kg := v_kg + least(greatest(coalesce((v_item->>'kg')::numeric,0),0),20);
  end loop;
  if v_kg < 1 then raise exception 'Minimum order is 1 kg'; end if;

  select count(*) into v_open from public.orders
   where phone = v_phone and status in ('new','confirmed','out_for_delivery')
     and created_at > now() - interval '1 day';
  if v_open >= 3 then raise exception 'Too many open orders'; end if;

  insert into public.customers(phone, name) values (v_phone, left(trim(p->>'name'),60))
  on conflict (phone) do update set name = excluded.name;

  select * into c from public.customers where phone = v_phone for update;
  if c.rewards_pending > 0 then
    v_free := true;
    update public.customers set rewards_pending = rewards_pending - 1 where phone = v_phone;
  end if;

  v_code := 'T' || to_char(now() at time zone 'Asia/Kolkata','DDMM') || '-' || lpad((floor(random()*9000)+1000)::text,4,'0');

  insert into public.orders(code, phone, name, apartment, flat, address, lat, lng, near, items, total_kg, slot, free_item)
  values (v_code, v_phone, left(trim(p->>'name'),60), left(p->>'apartment',80), left(p->>'flat',40),
          left(p->>'address',240), v_lat, v_lng, left(p->>'near',60), p->'items', v_kg,
          left(coalesce(p->>'slot',''),40), v_free);

  update public.customers set total_orders = total_orders + 1 where phone = v_phone;
  select * into c from public.customers where phone = v_phone;
  return json_build_object('code', v_code, 'free_item', v_free, 'stamps', c.stamps, 'rewards', c.rewards_pending);
end $$;

-- ---------- loyalty: stamp on delivery, refund reward on cancel ----------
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
    if new.free_item then
      update public.customers set rewards_pending = rewards_pending + 1 where phone = new.phone;
    end if;
  elsif new.status = 'confirmed' and old.status = 'new' then
    new.confirmed_at := now();
  elsif new.status = 'out_for_delivery' and old.status <> 'out_for_delivery' then
    new.picked_at := now();
  end if;
  return new;
end $$;

drop trigger if exists order_status_trg on public.orders;
create trigger order_status_trg before update of status on public.orders
for each row execute function public.on_order_status();

-- ---------- access rules ----------
-- Customers (anonymous) can only call the two functions above; no direct table access.
revoke all on public.orders, public.customers, public.staff from anon;
grant execute on function public.place_order(jsonb) to anon, authenticated;
grant execute on function public.loyalty_status(text) to anon, authenticated;
grant select, update on public.orders to authenticated;
grant select, update on public.customers to authenticated;
grant select on public.staff to authenticated;
grant insert, update, delete on public.staff to authenticated;

drop policy if exists staff_read on public.staff;
create policy staff_read on public.staff for select to authenticated
  using (user_id = auth.uid() or public.my_role() in ('owner','staff'));
drop policy if exists staff_owner_write on public.staff;
create policy staff_owner_write on public.staff for all to authenticated
  using (public.my_role() = 'owner') with check (public.my_role() = 'owner');

drop policy if exists customers_staff on public.customers;
create policy customers_staff on public.customers for select to authenticated
  using (public.my_role() in ('owner','staff'));
drop policy if exists customers_owner_update on public.customers;
create policy customers_owner_update on public.customers for update to authenticated
  using (public.my_role() = 'owner') with check (public.my_role() = 'owner');

drop policy if exists orders_staff_read on public.orders;
create policy orders_staff_read on public.orders for select to authenticated
  using (public.my_role() in ('owner','staff') or (public.my_role() = 'partner' and partner_id = auth.uid()));
drop policy if exists orders_staff_update on public.orders;
create policy orders_staff_update on public.orders for update to authenticated
  using (public.my_role() in ('owner','staff') or (public.my_role() = 'partner' and partner_id = auth.uid()))
  with check (public.my_role() in ('owner','staff') or (public.my_role() = 'partner' and partner_id = auth.uid()));

-- live updates for dashboard / partner app
do $$ begin
  alter publication supabase_realtime add table public.orders;
exception when others then null; end $$;
