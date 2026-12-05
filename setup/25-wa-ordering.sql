-- Step 25: WhatsApp ordering bot (YCloud, same number as the WhatsApp Business app).
-- Adds chat sessions, a price list for the bot, and a secret so only our database can ask the bot to send order updates.

create table if not exists public.wa_session (
  phone text primary key,
  lang text,                                   -- en | kn | hi
  step text,                                   -- where the customer is in the chat
  cart jsonb not null default '[]'::jsonb,     -- [{id, opt, q}]
  data jsonb not null default '{}'::jsonb,     -- temporary answers (item, address, slot...)
  human_until timestamptz,                     -- bot stays quiet until this time (shop is chatting)
  updated_at timestamptz not null default now()
);
alter table public.wa_session enable row level security;
drop policy if exists wa_session_staff on public.wa_session;
create policy wa_session_staff on public.wa_session for select to authenticated using (public.my_role() in ('owner','staff','manager'));

-- today's price per item, with skin and skinless (only the bot's service key calls this)
create or replace function public.wa_prices() returns json
language sql stable security definer set search_path = public as $$
  select coalesce(json_object_agg(item_id, json_build_object('r', public.rate_of(item_id), 'r2', public.rate_of2(item_id, 'Skinless'), 'u', coalesce(unit,'kg'))), '{}'::json)
  from public.prices
$$;
revoke execute on function public.wa_prices() from public, anon, authenticated;

-- secret shared between the database and the bot, so nobody else can trigger order messages
insert into public.settings(key, value) values ('wa_hook_secret', encode(extensions.gen_random_bytes(24), 'hex'))
  on conflict (key) do nothing;

create or replace function public.wa_notify() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare k text; fin text; sec text;
begin
  if coalesce((select value from public.settings where key = 'wa_bot'),'off') <> 'on' then return new; end if;
  fin := coalesce((select value from public.settings where key = 'wa_final'),'ofd');
  sec := (select value from public.settings where key = 'wa_hook_secret');
  if new.paid and not coalesce(old.paid,false) then k := 'paid';
  elsif fin = 'ofd' and new.status = 'out_for_delivery' and old.status is distinct from 'out_for_delivery' then k := 'ofd';
  elsif fin = 'delivered' and new.status = 'delivered' and old.status is distinct from 'delivered' then k := 'delivered';
  end if;
  if k is not null then
    perform net.http_post(
      url := 'https://tefofeybcarizgbwngld.supabase.co/functions/v1/wa-bot',
      body := jsonb_build_object('order_id', new.id, 'kind', k),
      headers := jsonb_build_object('Content-Type','application/json','x-tcm-secret', coalesce(sec,'')));
  end if;
  return new;
end $$;

-- cheapest setup: only the "payment received" message is sent (out-for-delivery shows on the tracking page)
update public.settings set value = 'none' where key = 'wa_final';

select 'TAMANNA_STEP25_OK' as result;
