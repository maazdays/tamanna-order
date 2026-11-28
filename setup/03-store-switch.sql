-- Step 2b: store open / close switch
insert into public.settings(key, value) values ('store_open','true') on conflict (key) do nothing;

create or replace function public.store_status() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('open', coalesce((select value from public.settings where key = 'store_open'),'true') = 'true')
$$;
grant execute on function public.store_status() to anon, authenticated;

-- staff (not only owner) can open/close the store
drop policy if exists settings_staff_toggle on public.settings;
create policy settings_staff_toggle on public.settings for update to authenticated
  using (key = 'store_open' and public.my_role() in ('owner','staff'))
  with check (key = 'store_open' and public.my_role() in ('owner','staff'));

-- refuse new orders while the store is closed
create or replace function public.check_store_open() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if coalesce((select value from public.settings where key = 'store_open'),'true') <> 'true' then
    raise exception 'Store is closed';
  end if;
  return new;
end $$;
drop trigger if exists orders_store_open on public.orders;
create trigger orders_store_open before insert on public.orders
for each row execute function public.check_store_open();

select 'TAMANNA_STORE_SWITCH_OK' as result;
