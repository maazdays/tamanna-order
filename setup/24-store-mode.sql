-- 3-way shop status: open / busy (high demand) / closed today
insert into public.settings(key, value) values ('store_mode','open') on conflict (key) do nothing;
update public.settings set value = case when coalesce((select value from public.settings where key='store_open'),'true')='true' then 'open' else 'busy' end
 where key = 'store_mode';

create or replace function public.set_store_mode(p_mode text) returns json
language plpgsql security definer set search_path = public as $$
begin
  if coalesce(public.my_role(),'') not in ('owner','staff') then raise exception 'Not allowed'; end if;
  if p_mode not in ('open','busy','closed') then raise exception 'Bad mode'; end if;
  update public.settings set value = p_mode where key = 'store_mode';
  update public.settings set value = case when p_mode = 'open' then 'true' else 'false' end where key = 'store_open';
  return json_build_object('mode', p_mode);
end $$;
revoke all on function public.set_store_mode(text) from public, anon;
grant execute on function public.set_store_mode(text) to authenticated;

create or replace function public.public_info() returns json
language sql stable security definer set search_path = public as $$
  select json_build_object(
    'open', coalesce((select value from public.settings where key = 'store_open'),'true') = 'true',
    'mode', coalesce((select value from public.settings where key = 'store_mode'),'open'),
    'bulk_off', nullif((select value from public.settings where key = 'bulk_off'),''),
    'special_day', case when nullif((select value from public.settings where key = 'special_day'),'')::date >= (now() at time zone 'Asia/Kolkata')::date
                        then (select value from public.settings where key = 'special_day') end,
    'special_label', nullif((select value from public.settings where key = 'special_label'),''))
$$;
grant execute on function public.public_info() to anon, authenticated;
