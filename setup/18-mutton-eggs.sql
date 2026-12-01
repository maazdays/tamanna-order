-- Step 18: mutton cuts, white eggs, chicken wings and keema
insert into public.prices(item_id, name, unit, descr, opts, sort, active, coming_soon) values
  ('c_keema','Chicken Keema','kg','Fresh minced chicken',null,45,true,false),
  ('wings','Chicken Wings','kg','Whole wings, cleaned',null,55,true,false),
  ('mt_curry','Mutton Curry Cut','kg','Medium pieces with bone',null,200,true,false),
  ('mt_biryani','Mutton Biryani Cut','kg','Bigger pieces with bone and some fat',null,210,true,false),
  ('mt_boneless','Mutton Boneless','kg','Clean boneless pieces',null,220,true,false),
  ('mt_keema','Mutton Keema','kg','Fresh minced mutton',null,230,true,false),
  ('mt_chops','Mutton Chops','kg','Rib chops for fry and gravy',null,240,true,false),
  ('egg_6','White Eggs (6 pcs)','pc','Farm fresh white eggs',null,300,true,false),
  ('egg_12','White Eggs (12 pcs)','pc','Farm fresh white eggs',null,310,true,false),
  ('egg_30','White Eggs (tray of 30)','pc','Full tray, farm fresh',null,320,true,false)
on conflict (item_id) do update set name=excluded.name, unit=excluded.unit, descr=excluded.descr, sort=excluded.sort, active=true, coming_soon=false;
update public.prices set active=false where item_id='mutton';
update public.prices set opts='["With skin","Skinless"]'::jsonb where item_id in ('legs','wings') and opts is null;
select 'TAMANNA_STEP18_OK' as result;
