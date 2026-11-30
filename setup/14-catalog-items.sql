-- Step 14: item catalog managed from the dashboard (add items, photo, show/hide, order).
alter table public.prices add column if not exists descr text;
alter table public.prices add column if not exists opts jsonb;
alter table public.prices add column if not exists emoji text;
alter table public.prices add column if not exists active boolean not null default true;
alter table public.prices add column if not exists sort int not null default 100;
alter table public.prices add column if not exists img text;
alter table public.prices add column if not exists coming_soon boolean not null default false;

update public.prices set descr = v.d, opts = v.o::jsonb, emoji = v.e, sort = v.s, coming_soon = v.cs
from (values
  ('curry','Medium size pieces','["With skin","Skinless"]','🍗',10,false),
  ('biryani','Medium size pieces for biryani','["With skin","Skinless"]','🍛',20,false),
  ('boneless','Clean boneless, medium pieces',null,'🥩',30,false),
  ('kabab','Boneless cubes for kabab & tikka',null,'🍢',40,false),
  ('legs','Whole legs',null,'🍗',50,false),
  ('whole','Cleaned, medium cut',null,'🐔',60,false),
  ('mutton','Coming soon',null,'🥩',70,true),
  ('m_chicken','1 pack',null,'🌶️',110,false),
  ('m_biryani','1 pack',null,'🌶️',120,false),
  ('m_kabab','1 pack',null,'🔥',130,false),
  ('m_gg','1 pack',null,'🧄',140,false),
  ('m_lemon','3 pieces',null,'🍋',150,false)
) as v(id,d,o,e,s,cs) where public.prices.item_id = v.id and public.prices.descr is null;

grant insert on public.prices to authenticated;

create or replace function public.catalog() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('id', item_id, 'name', name, 'descr', descr, 'unit', unit, 'opts', opts,
           'emoji', emoji, 'img', img, 'off', coming_soon, 'price', public.rate_of(item_id)) order by sort, name), '[]'::json)
  from public.prices where active
$$;
grant execute on function public.catalog() to anon, authenticated;

-- public photo bucket for item pictures (shop staff upload)
insert into storage.buckets (id, name, public) values ('item-photos','item-photos', true) on conflict (id) do update set public = true;
drop policy if exists item_photos_staff_insert on storage.objects;
create policy item_photos_staff_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'item-photos' and public.my_role() in ('owner','staff'));
drop policy if exists item_photos_staff_update on storage.objects;
create policy item_photos_staff_update on storage.objects for update to authenticated
  using (bucket_id = 'item-photos' and public.my_role() in ('owner','staff'));
drop policy if exists item_photos_read on storage.objects;
create policy item_photos_read on storage.objects for select to anon, authenticated using (bucket_id = 'item-photos');
select 'TAMANNA_STEP14_OK' as result;
