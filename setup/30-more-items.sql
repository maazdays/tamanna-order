-- Step 30: more meat items like the big apps (fish excluded). Start in stock = false until owner sets a rate.
insert into public.prices(item_id, name, unit, descr, opts, sort, active, coming_soon) values
  ('c_curry_lg','Chicken Curry Cut (Large Pieces)','kg','Big bone-in pieces for gravy and biryani-style curry',null,11,true,true),
  ('c_thigh','Chicken Thigh (Bone-in)','kg','Juicy dark meat, great for tandoori and grill',null,35,true,true),
  ('c_strips','Chicken Breast Strips','kg','Boneless strips for stir fry, wraps and noodles',null,33,true,true),
  ('c_drumette','Chicken Wing Drumettes','kg','Meaty upper wing pieces for fry and BBQ',null,56,true,true),
  ('c_neck','Chicken Neck','kg','For soups, stock and spicy curry',null,76,true,true),
  ('mt_shoulder','Mutton Shoulder','kg','Bone-in shoulder pieces, rich and tender for curry',null,212,true,true),
  ('mt_leg','Mutton Leg (Raan)','kg','Whole or cut leg for raan roast and biryani',null,214,true,true),
  ('mt_heart','Mutton Heart','kg','Cleaned, for fry and masala',null,256,true,true),
  ('mt_spleen','Mutton Spleen (Tilli)','kg','Cleaned, for fry',null,259,true,true),
  ('mt_head','Mutton Head Meat (Thalakari)','kg','Cleaned head meat for traditional curry',null,262,true,true)
on conflict (item_id) do nothing;
-- show liver, gizzard and Nati items (owner still sets the rate)
update public.prices set coming_soon=false where item_id in ('c_liveronly','c_gizzard','nati_curry','nati_whole');
