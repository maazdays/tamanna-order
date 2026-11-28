-- Step 2 additions: staff sign-up requests, owner bootstrap, order amount/payment, delivery photo storage
create table if not exists public.staff_requests (
  user_id uuid primary key references auth.users(id) on delete cascade,
  email text,
  name text,
  phone text,
  wants text not null default 'partner' check (wants in ('staff','partner')),
  created_at timestamptz not null default now()
);
alter table public.staff_requests enable row level security;
grant select, insert, delete on public.staff_requests to authenticated;
drop policy if exists req_insert_own on public.staff_requests;
create policy req_insert_own on public.staff_requests for insert to authenticated with check (user_id = auth.uid());
drop policy if exists req_read on public.staff_requests;
create policy req_read on public.staff_requests for select to authenticated using (user_id = auth.uid() or public.my_role() = 'owner');
drop policy if exists req_owner_delete on public.staff_requests;
create policy req_owner_delete on public.staff_requests for delete to authenticated using (user_id = auth.uid() or public.my_role() = 'owner');

alter table public.orders add column if not exists amount numeric(10,2);
alter table public.orders add column if not exists paid boolean not null default false;

-- settings: owner email lives here so it can be changed when the brand Gmail is ready
create table if not exists public.settings (
  key text primary key,
  value text not null
);
alter table public.settings enable row level security;
insert into public.settings(key, value) values ('owner_email','maaz3062002@gmail.com'),('upi_id',''),('shop_phone','9945894378') on conflict (key) do nothing;
grant select, update on public.settings to authenticated;
drop policy if exists settings_staff_read on public.settings;
create policy settings_staff_read on public.settings for select to authenticated using (public.my_role() in ('owner','staff'));
drop policy if exists settings_owner_write on public.settings;
create policy settings_owner_write on public.settings for update to authenticated using (public.my_role() = 'owner') with check (public.my_role() = 'owner');

-- the owner email becomes owner automatically on first login
create or replace function public.claim_owner() returns text
language plpgsql security definer set search_path = public as $$
declare v_email text := lower(coalesce(auth.jwt()->>'email',''));
begin
  if auth.uid() is null then return 'no-user'; end if;
  if exists (select 1 from public.staff where user_id = auth.uid()) then
    return (select role from public.staff where user_id = auth.uid());
  end if;
  if v_email <> '' and v_email = lower((select value from public.settings where key = 'owner_email')) then
    insert into public.staff(user_id, name, role) values (auth.uid(), 'Owner', 'owner');
    return 'owner';
  end if;
  return 'none';
end $$;
grant execute on function public.claim_owner() to authenticated;

-- owner approves a sign-up request
create or replace function public.approve_staff(p_user uuid, p_role text, p_name text, p_phone text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if public.my_role() <> 'owner' then raise exception 'Only owner'; end if;
  if p_role not in ('staff','partner') then raise exception 'Bad role'; end if;
  insert into public.staff(user_id, name, phone, role) values (p_user, p_name, p_phone, p_role)
  on conflict (user_id) do update set name = excluded.name, phone = excluded.phone, role = excluded.role, active = true;
  delete from public.staff_requests where user_id = p_user;
end $$;
grant execute on function public.approve_staff(uuid, text, text, text) to authenticated;

-- private bucket for delivery photos
insert into storage.buckets (id, name, public) values ('delivery-photos', 'delivery-photos', false)
on conflict (id) do nothing;
drop policy if exists photos_upload on storage.objects;
create policy photos_upload on storage.objects for insert to authenticated
  with check (bucket_id = 'delivery-photos' and public.my_role() in ('owner','staff','partner'));
drop policy if exists photos_read on storage.objects;
create policy photos_read on storage.objects for select to authenticated
  using (bucket_id = 'delivery-photos' and public.my_role() in ('owner','staff','partner'));

-- realtime for staff list changes too
do $$ begin
  alter publication supabase_realtime add table public.staff_requests;
exception when others then null; end $$;

select 'TAMANNA_STEP2_OK' as result;
