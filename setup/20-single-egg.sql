-- Step 20: single egg (sold per piece, add any number)
insert into public.prices(item_id, name, unit, descr, opts, sort, active, coming_soon) values
  ('egg_1','White Egg (1 pc)','pc','Single farm fresh egg – add as many as you need',null,295,true,false)
on conflict (item_id) do update set name=excluded.name, unit=excluded.unit, descr=excluded.descr, sort=excluded.sort, active=true, coming_soon=false;
select 'TAMANNA_STEP20_OK' as result;
