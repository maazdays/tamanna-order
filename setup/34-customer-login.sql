-- Step 34: customer sign-in (phone + WhatsApp OTP), customer profile with % complete,
-- WhatsApp hand-over alerts for the store app, and product reviews.
-- Nothing existing is changed or deleted. Customers never read tables directly: only through the functions below.

-- ---------- help alerts (AI hands a chat to the team) ----------
create table if not exists public.wa_help (
  id bigserial primary key, phone text not null, name text, note text,
  created_at timestamptz not null default now(), done_at timestamptz, done_by uuid);
create index if not exists wa_help_open on public.wa_help (created_at desc) where done_at is null;
alter table public.wa_help enable row level security;
drop policy if exists wa_help_read on public.wa_help;
create policy wa_help_read on public.wa_help for select to authenticated using (coalesce(public.my_role(),'') in ('owner','staff','manager'));
drop policy if exists wa_help_done on public.wa_help;
create policy wa_help_done on public.wa_help for update to authenticated using (coalesce(public.my_role(),'') in ('owner','staff','manager')) with check (coalesce(public.my_role(),'') in ('owner','staff','manager'));
revoke all on public.wa_help from anon, authenticated;
grant select on public.wa_help to authenticated;
grant update (done_at, done_by) on public.wa_help to authenticated;
grant all on public.wa_help to service_role;
grant usage, select on sequence public.wa_help_id_seq to service_role;

-- ---------- customers ----------
create table if not exists public.customer_profile (
  phone text primary key, name text, email text, email_verified boolean not null default false,
  dob date, gender text, created_at timestamptz not null default now(), updated_at timestamptz not null default now());
create table if not exists public.cust_otp (
  id bigserial primary key, phone text not null, code_hash text not null, tries int not null default 0,
  expires_at timestamptz not null, used_at timestamptz, ip text, created_at timestamptz not null default now());
create index if not exists cust_otp_phone on public.cust_otp (phone, created_at desc);
create table if not exists public.cust_session (
  token uuid primary key default gen_random_uuid(), phone text not null,
  created_at timestamptz not null default now(), last_seen timestamptz not null default now());
alter table public.customer_profile enable row level security;
alter table public.cust_otp enable row level security;
alter table public.cust_session enable row level security;
revoke all on public.customer_profile, public.cust_otp, public.cust_session from anon, authenticated;
drop policy if exists cust_profile_staff on public.customer_profile;
create policy cust_profile_staff on public.customer_profile for select to authenticated using (coalesce(public.my_role(),'') in ('owner','staff','manager'));
grant select on public.customer_profile to authenticated;
insert into public.settings(key, value) values ('cust_login', 'off') on conflict (key) do nothing;  -- off | optional | required

create or replace function public.cust_json(ph text) returns json
language sql stable security definer set search_path = public as $$
  select json_build_object('phone', p.phone, 'name', p.name, 'email', p.email, 'email_verified', p.email_verified,
    'dob', p.dob, 'gender', p.gender,
    'pct', 25 + case when coalesce(p.name,'') <> '' then 25 else 0 end + case when p.email_verified then 20 when coalesce(p.email,'') <> '' then 10 else 0 end
               + case when p.dob is not null then 20 else 0 end + case when coalesce(p.gender,'') <> '' then 10 else 0 end)
  from public.customer_profile p where p.phone = ph
$$;
revoke execute on function public.cust_json(text) from public, anon, authenticated;

create or replace function public.cust_login_mode() returns text
language sql stable security definer set search_path = public as $$
  select coalesce((select value from public.settings where key = 'cust_login'), 'off')
$$;

create or replace function public.otp_request(p_phone text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare ph text := right(regexp_replace(coalesce(p_phone,''), '\D', '', 'g'), 10); c text; sec text; n int; v_ip text;
begin
  begin v_ip := split_part(coalesce(current_setting('request.headers', true)::json->>'cf-connecting-ip', current_setting('request.headers', true)::json->>'x-forwarded-for', ''), ',', 1); exception when others then v_ip := ''; end;
  if v_ip <> '' and (select count(*) from public.cust_otp o2 where o2.ip = v_ip and created_at > now() - interval '1 hour') >= 10 then raise exception 'Too many codes. Try again after some time'; end if;
  if (select count(*) from public.cust_otp where created_at > now() - interval '1 hour') >= 300 then raise exception 'Sign-in is busy. Please try again in a few minutes'; end if;
  if length(ph) <> 10 or left(ph,1) not in ('6','7','8','9') then raise exception 'Invalid phone number'; end if;
  if exists (select 1 from public.cust_otp where phone = ph and created_at > now() - interval '40 seconds') then raise exception 'Please wait a few seconds'; end if;
  select count(*) into n from public.cust_otp where phone = ph and created_at > now() - interval '1 hour';
  if n >= 5 then raise exception 'Too many codes. Try again after some time'; end if;
  c := lpad((abs(('x' || encode(gen_random_bytes(6), 'hex'))::bit(48)::bigint) % 1000000)::text, 6, '0');
  insert into public.cust_otp(phone, code_hash, expires_at, ip) values (ph, encode(digest(ph || ':' || c, 'sha256'), 'hex'), now() + interval '10 minutes', nullif(v_ip,''));
  sec := (select value from public.settings where key = 'wa_hook_secret');
  perform net.http_post(url := 'https://tefofeybcarizgbwngld.supabase.co/functions/v1/wa-bot',
    body := jsonb_build_object('kind', 'otp', 'phone', ph, 'code', c),
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-tcm-secret', coalesce(sec, '')));
  return json_build_object('sent', true);
end $$;

create or replace function public.otp_verify(p_phone text, p_code text) returns json
language plpgsql security definer set search_path = public, extensions as $$
declare ph text := right(regexp_replace(coalesce(p_phone,''), '\D', '', 'g'), 10); r public.cust_otp; tok uuid;
begin
  select * into r from public.cust_otp where phone = ph and used_at is null and expires_at > now() order by created_at desc limit 1;
  if r.id is null then raise exception 'Code expired. Ask for a new code'; end if;
  if r.tries >= 5 then raise exception 'Too many wrong tries. Ask for a new code'; end if;
  if r.code_hash <> encode(digest(ph || ':' || regexp_replace(coalesce(p_code,''), '\D', '', 'g'), 'sha256'), 'hex') then
    update public.cust_otp set tries = tries + 1 where id = r.id;
    raise exception 'Wrong code';
  end if;
  update public.cust_otp set used_at = now() where id = r.id;
  insert into public.customer_profile(phone, name)
    values (ph, (select o.name from public.orders o where o.phone = ph and coalesce(o.note,'') not like 'Booked by%' order by o.created_at desc limit 1))
    on conflict (phone) do nothing;
  insert into public.cust_session(phone) values (ph) returning token into tok;
  return json_build_object('token', tok, 'profile', public.cust_json(ph));
end $$;

create or replace function public.cust_phone(p_token uuid) returns text
language sql security definer set search_path = public as $$
  update public.cust_session set last_seen = now() where token = p_token and created_at > now() - interval '180 days' returning phone
$$;
revoke execute on function public.cust_phone(uuid) from public, anon, authenticated;

create or replace function public.cust_me(p_token uuid) returns json
language plpgsql security definer set search_path = public as $$
declare ph text := public.cust_phone(p_token);
begin
  if ph is null then return null; end if;
  return public.cust_json(ph);
end $$;

create or replace function public.cust_update(p_token uuid, p jsonb) returns json
language plpgsql security definer set search_path = public as $$
declare ph text := public.cust_phone(p_token); d date; g text; e text;
begin
  if ph is null then raise exception 'Please sign in again'; end if;
  if p ? 'dob' and coalesce(p->>'dob','') <> '' then
    d := (p->>'dob')::date;
    if d > (current_date - interval '13 years')::date or d < (current_date - interval '110 years')::date then raise exception 'Please check the birth date'; end if;
  end if;
  g := nullif(p->>'gender','');
  if g is not null and g not in ('female','male','other','prefer_not') then g := null; end if;
  e := lower(trim(nullif(p->>'email','')));
  if e is not null and e !~ '^[^@\s]+@[^@\s]+\.[^@\s]+$' then raise exception 'Please check the email'; end if;
  update public.customer_profile set
    name = coalesce(nullif(trim(p->>'name'),''), name),
    dob = coalesce(d, dob),
    gender = coalesce(g, gender),
    email_verified = case when e is not null and e is distinct from email then false else email_verified end,
    email = coalesce(e, email),
    updated_at = now()
  where phone = ph;
  return public.cust_json(ph);
end $$;

create or replace function public.cust_orders(p_token uuid) returns json
language plpgsql security definer set search_path = public as $$
declare ph text := public.cust_phone(p_token);
begin
  if ph is null then return null; end if;
  return coalesce((select json_agg(x order by x.created_at desc) from (
    select code, pay_token, amount, status, paid, ready, slot, created_at, items
    from public.orders where phone = ph order by created_at desc limit 30) x), '[]'::json);
end $$;

create or replace function public.cust_logout(p_token uuid) returns void
language sql security definer set search_path = public as $$
  delete from public.cust_session where token = p_token
$$;

-- ---------- product reviews (only from delivered orders) ----------
create table if not exists public.product_reviews (
  id bigserial primary key, order_id bigint not null, item_id text not null,
  rating int not null check (rating between 1 and 5), body text, name text,
  hidden boolean not null default false, created_at timestamptz not null default now(),
  unique (order_id, item_id));
alter table public.product_reviews enable row level security;
revoke all on public.product_reviews from anon, authenticated;
drop policy if exists product_reviews_staff on public.product_reviews;
create policy product_reviews_staff on public.product_reviews for all to authenticated using (coalesce(public.my_role(),'') in ('owner','staff','manager')) with check (coalesce(public.my_role(),'') in ('owner','staff','manager'));
grant select, update (hidden) on public.product_reviews to authenticated;

create or replace function public.submit_item_reviews(p_code text, p_token uuid, p_reviews jsonb) returns int
language plpgsql security definer set search_path = public as $$
declare o public.orders; r jsonb; n int := 0; ids text[];
begin
  select * into o from public.orders where code = p_code and pay_token = p_token;
  if o.id is null then raise exception 'Order not found'; end if;
  if o.status <> 'delivered' then raise exception 'You can review after delivery'; end if;
  select array_agg(x->>'id') into ids from jsonb_array_elements(o.items) x;
  for r in select * from jsonb_array_elements(coalesce(p_reviews, '[]'::jsonb)) loop
    if (r->>'id') = any(ids) and (r->>'rating') ~ '^[1-5]$' then
      insert into public.product_reviews(order_id, item_id, rating, body, name)
        values (o.id, r->>'id', (r->>'rating')::int, left(nullif(trim(r->>'text'),''), 500), split_part(coalesce(o.name,'Customer'),' ',1))
        on conflict (order_id, item_id) do update set rating = excluded.rating, body = excluded.body, created_at = now();
      n := n + 1;
    end if;
  end loop;
  return n;
end $$;

create or replace function public.item_ratings() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(item_id, json_build_object('a', a, 'n', n)), '{}'::json)
  from (select item_id, round(avg(rating)::numeric, 1) a, count(*) n from public.product_reviews where not hidden group by item_id) t
$$;

create or replace function public.item_reviews(p_item text) returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_agg(json_build_object('r', rating, 't', body, 'n', name, 'at', created_at) order by created_at desc), '[]'::json)
  from (select * from public.product_reviews where item_id = p_item and not hidden order by created_at desc limit 20) t
$$;

revoke execute on function public.otp_request(text), public.otp_verify(text,text), public.cust_me(uuid), public.cust_update(uuid,jsonb),
  public.cust_orders(uuid), public.cust_logout(uuid), public.cust_login_mode(), public.submit_item_reviews(text,uuid,jsonb),
  public.item_ratings(), public.item_reviews(text) from public;
grant execute on function public.otp_request(text), public.otp_verify(text,text), public.cust_me(uuid), public.cust_update(uuid,jsonb),
  public.cust_orders(uuid), public.cust_logout(uuid), public.cust_login_mode(), public.submit_item_reviews(text,uuid,jsonb),
  public.item_ratings(), public.item_reviews(text) to anon, authenticated;

select 'TAMANNA_STEP34_OK' as result;
