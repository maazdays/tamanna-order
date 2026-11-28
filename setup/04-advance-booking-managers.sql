-- Step 2c: advance booking (today/tomorrow) and owner-added managers/partners by email
alter table public.orders add column if not exists delivery_date date not null default ((now() at time zone 'Asia/Kolkata')::date);
create index if not exists orders_date_idx on public.orders(delivery_date);

create or replace function public.place_order(p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_phone text := right(regexp_replace(coalesce(p->>'phone',''),'\D','','g'),10);
  v_lat double precision := (p->>'lat')::double precision;
  v_lng double precision := (p->>'lng')::double precision;
  v_kg numeric := 0; v_item jsonb; v_free boolean := false;
  v_code text; v_open int; c public.customers;
  v_today date := (now() at time zone 'Asia/Kolkata')::date;
  v_date date := coalesce(nullif(p->>'date','')::date, (now() at time zone 'Asia/Kolkata')::date);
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
  if v_date < v_today or v_date > v_today + 1 then raise exception 'Invalid delivery date'; end if;

  select count(*) into v_open from public.orders
   where phone = v_phone and status in ('new','confirmed','out_for_delivery')
     and created_at > now() - interval '2 days';
  if v_open >= 3 then raise exception 'Too many open orders'; end if;

  insert into public.customers(phone, name) values (v_phone, left(trim(p->>'name'),60))
  on conflict (phone) do update set name = excluded.name;

  select * into c from public.customers where phone = v_phone for update;
  if c.rewards_pending > 0 then
    v_free := true;
    update public.customers set rewards_pending = rewards_pending - 1 where phone = v_phone;
  end if;

  v_code := 'T' || to_char(now() at time zone 'Asia/Kolkata','DDMM') || '-' || lpad((floor(random()*9000)+1000)::text,4,'0');

  insert into public.orders(code, phone, name, apartment, flat, address, lat, lng, near, items, total_kg, slot, free_item, delivery_date)
  values (v_code, v_phone, left(trim(p->>'name'),60), left(p->>'apartment',80), left(p->>'flat',40),
          left(p->>'address',240), v_lat, v_lng, left(p->>'near',60), p->'items', v_kg,
          left(coalesce(p->>'slot',''),40), v_free, v_date);

  update public.customers set total_orders = total_orders + 1 where phone = v_phone;
  select * into c from public.customers where phone = v_phone;
  return json_build_object('code', v_code, 'free_item', v_free, 'stamps', c.stamps, 'rewards', c.rewards_pending);
end $$;

-- store closed blocks only same-day orders; booking for tomorrow stays open
create or replace function public.check_store_open() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select value from public.settings where key = 'store_open'),'true') <> 'true'
     and new.delivery_date <= (now() at time zone 'Asia/Kolkata')::date then
    raise exception 'Store is closed';
  end if;
  return new;
end $$;

-- owner adds a manager or partner by email; they get access on first login
create table if not exists public.staff_invites (
  email text primary key,
  name text not null,
  phone text,
  role text not null check (role in ('staff','partner')),
  created_at timestamptz not null default now()
);
alter table public.staff_invites enable row level security;
grant select, insert, update, delete on public.staff_invites to authenticated;
drop policy if exists invites_owner on public.staff_invites;
create policy invites_owner on public.staff_invites for all to authenticated
  using (public.my_role() = 'owner') with check (public.my_role() = 'owner');

create or replace function public.claim_owner() returns text
language plpgsql security definer set search_path = public as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email','')); inv public.staff_invites;
begin
  if auth.uid() is null then return 'no-user'; end if;
  if exists (select 1 from public.staff where user_id = auth.uid()) then
    return (select case when active then role else 'disabled' end from public.staff where user_id = auth.uid());
  end if;
  if v_email <> '' and v_email = lower((select value from public.settings where key = 'owner_email')) then
    insert into public.staff(user_id, name, role) values (auth.uid(), 'Owner', 'owner');
    return 'owner';
  end if;
  select * into inv from public.staff_invites where lower(email) = v_email;
  if found then
    insert into public.staff(user_id, name, phone, role) values (auth.uid(), inv.name, inv.phone, inv.role);
    delete from public.staff_invites where email = inv.email;
    delete from public.staff_requests where user_id = auth.uid();
    return inv.role;
  end if;
  return 'none';
end $$;
grant execute on function public.claim_owner() to authenticated;

select 'TAMANNA_STEP2C_OK' as result;
