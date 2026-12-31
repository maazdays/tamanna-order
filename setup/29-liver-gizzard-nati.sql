-- Step 29: separate chicken liver and gizzard, and country chicken (Nati).
-- New items start OUT OF STOCK (coming_soon = true) until the owner sets a rate and turns them on.
insert into public.prices(item_id, name, unit, descr, opts, sort, active, coming_soon) values
  ('c_liveronly','Chicken Liver','kg','Only liver, cleaned, for fry and pepper masala',null,71,true,true),
  ('c_gizzard','Chicken Gizzard','kg','Only gizzard (stomach), cleaned, for fry and curry',null,72,true,true),
  ('nati_curry','Country Chicken (Nati) Curry Cut','kg','Naati koli, small bone-in pieces, cut after you order',null,80,true,true),
  ('nati_whole','Country Chicken (Nati) Whole','kg','Whole naati koli, cleaned, cut to your choice',null,82,true,true)
on conflict (item_id) do nothing;
update public.prices set name = 'Chicken Liver & Gizzard Mix' where item_id = 'c_liver';
