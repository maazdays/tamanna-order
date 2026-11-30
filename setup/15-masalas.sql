-- Step 15: remove veg extras, add more masala types (no brands; rate set from dashboard).
update public.prices set active = false where item_id in ('m_gg','m_lemon');
update public.prices set name = 'Kabab Masala (pack)', descr = 'For kabab & tikka' where item_id = 'm_kabab';
insert into public.prices(item_id, name, unit, descr, emoji, sort) values
  ('m_tandoori','Tandoori Masala (pack)','pc','For tandoori & grill','🔥',125),
  ('m_65','Chicken 65 Masala (pack)','pc','Crispy Chicken 65','🌶️',131),
  ('m_chilli','Chilli Chicken Masala (pack)','pc','Spicy chilli chicken','🌶️',132),
  ('m_pepper','Pepper Chicken Masala (pack)','pc','Black pepper fry','🌶️',133),
  ('m_butter','Butter Chicken Masala (pack)','pc','Rich butter chicken gravy','🍛',134),
  ('m_fry','Chicken Fry Masala (pack)','pc','Dry fry / sukka','🌶️',135),
  ('m_ghee','Ghee Roast Masala (pack)','pc','Mangalore style ghee roast','🌶️',136),
  ('m_garam','Garam Masala (pack)','pc','Whole-spice blend','🌶️',137)
on conflict (item_id) do nothing;
update public.prices set descr = 'For chicken curry' where item_id = 'm_chicken' and (descr is null or descr = '1 pack');
update public.prices set descr = 'For dum biryani' where item_id = 'm_biryani' and (descr is null or descr = '1 pack');
select 'TAMANNA_STEP15_OK' as result;
