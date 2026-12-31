-- Step 30: separate With skin / Skinless items, Nati vs Country chicken, full meat range (no fish).
-- Prices are NOT set here: new items show "Rate updating" until the owner sets a price in the store app.

-- 1) With skin and Skinless as separate products (no option picker)
update public.prices set opts=null, name='Chicken Curry Cut (With Skin)' where item_id='curry';
update public.prices set opts=null, name='Chicken Biryani Cut (With Skin)' where item_id='biryani';
update public.prices set opts=null, name='Chicken Drumsticks (With Skin)' where item_id='legs';
update public.prices set opts=null, name='Chicken Wings (With Skin)' where item_id='wings';
update public.prices set name='Whole Chicken (Skinless)' where item_id='whole';

-- 2) Nati and Country chicken are different
update public.prices set name='Nati Chicken Curry Cut', coming_soon=false where item_id='nati_curry';
update public.prices set name='Nati Chicken Whole', coming_soon=false where item_id='nati_whole';

-- 3) Liver and gizzard back in stock
update public.prices set coming_soon=false where item_id in ('c_liveronly','c_gizzard');

-- 4) New items
insert into public.prices(item_id, name, unit, descr, sort, active, coming_soon) values
  ('curry_sl','Chicken Curry Cut (Skinless)','kg','Small bone-in pieces without skin for everyday curry',11,true,false),
  ('c_curry_lg','Chicken Curry Cut (Large Pieces)','kg','Big bone-in pieces for gravy and kurma',12,true,false),
  ('biryani_sl','Chicken Biryani Cut (Skinless)','kg','Big bone-in pieces without skin for dum biryani',21,true,false),
  ('c_strips','Chicken Breast Strips','kg','Boneless breast cut in thin strips for stir fry and wraps',33,true,false),
  ('c_thigh','Chicken Thigh (Bone-in)','kg','Juicy thigh pieces for tandoori and grill',35,true,false),
  ('c_thighbl','Chicken Thigh Boneless','kg','Boneless skinless thigh fillets, soft and juicy',36,true,false),
  ('c_steak','Chicken Breast Steaks','kg','Thin sliced breast for pan fry and grill',37,true,false),
  ('legs_sl','Chicken Drumsticks (Skinless)','kg','Skinless drumsticks for fry and tandoori',51,true,false),
  ('wings_sl','Chicken Wings (Skinless)','kg','Skinless wings for fry and BBQ',56,true,false),
  ('whole_sk','Whole Chicken (With Skin)','kg','Whole cleaned chicken with skin for roast',61,true,false),
  ('cc_curry','Country Chicken Curry Cut','kg','Country chicken bone-in pieces, firmer and tastier meat',84,true,false),
  ('cc_whole','Country Chicken Whole','kg','Whole cleaned country chicken',86,true,false),
  ('mt_lean','Mutton Lean Curry Cut','kg','Fat-trimmed bone-in pieces from ribs, neck and leg',202,true,false),
  ('mt_shoulder','Mutton Shoulder','kg','Bone-in shoulder pieces, rich and tender',212,true,false),
  ('mt_frontleg','Mutton Front Leg','kg','Front leg, whole or cut as you like',213,true,false),
  ('mt_leg','Mutton Hind Leg (Raan)','kg','Hind leg for raan roast and biryani',214,true,false),
  ('mt_lambkeema','Lamb Keema','kg','Lamb mince, soft texture for kebab and keema',232,true,false),
  ('mt_heart','Mutton Heart','kg','Cleaned goat heart for fry and masala',256,true,false),
  ('mt_tail','Mutton Tail','kg','Goat tail pieces with bone, rich for curry',262,true,false)
on conflict (item_id) do nothing;
