-- Step 23: WhatsApp bot – inbox, message log and order triggers.
-- Only 2 updates per order: payment confirmed, then out for delivery (or delivered – see wa_final setting).

create extension if not exists pg_net with schema extensions;

create table if not exists public.wa_inbox (
  id bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  phone text, name text, message text,
  seen boolean not null default false
);
create table if not exists public.wa_log (
  id bigint generated always as identity primary key,
  sent_at timestamptz not null default now(),
  phone text, order_id bigint, kind text, ok boolean not null default true, error text
);
create index if not exists wa_log_phone_kind on public.wa_log(phone, kind, sent_at desc);
create index if not exists wa_log_order_kind on public.wa_log(order_id, kind);
alter table public.wa_inbox enable row level security;
alter table public.wa_log enable row level security;
drop policy if exists wa_inbox_staff on public.wa_inbox;
create policy wa_inbox_staff on public.wa_inbox for all to authenticated using (public.my_role() in ('owner','staff','manager'));
drop policy if exists wa_log_staff on public.wa_log;
create policy wa_log_staff on public.wa_log for select to authenticated using (public.my_role() in ('owner','staff','manager'));

-- settings: bot on/off and which last message to send ('ofd' = out for delivery, 'delivered')
insert into public.settings(key, value) values ('wa_bot','off') on conflict (key) do nothing;
insert into public.settings(key, value) values ('wa_final','ofd') on conflict (key) do nothing;

create or replace function public.wa_notify() returns trigger
language plpgsql security definer set search_path = public, extensions as $$
declare k text; fin text;
begin
  if coalesce((select value from public.settings where key = 'wa_bot'),'off') <> 'on' then return new; end if;
  fin := coalesce((select value from public.settings where key = 'wa_final'),'ofd');
  if new.paid and not coalesce(old.paid,false) then k := 'paid';
  elsif fin = 'ofd' and new.status = 'out_for_delivery' and old.status is distinct from 'out_for_delivery' then k := 'ofd';
  elsif fin = 'delivered' and new.status = 'delivered' and old.status is distinct from 'delivered' then k := 'delivered';
  end if;
  if k is not null then
    perform net.http_post(
      url := 'https://tefofeybcarizgbwngld.supabase.co/functions/v1/wa-bot',
      body := jsonb_build_object('order_id', new.id, 'kind', k),
      headers := '{"Content-Type":"application/json"}'::jsonb);
  end if;
  return new;
end $$;

drop trigger if exists orders_wa_notify on public.orders;
create trigger orders_wa_notify after update of paid, status on public.orders
  for each row execute function public.wa_notify();

select 'TAMANNA_STEP23_OK' as result;
