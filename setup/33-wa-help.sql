-- Step 33: WhatsApp hand-over alerts.
-- When the AI assistant hands a chat to the team (complaint, refund, customer wants a person, booking problem),
-- the bot adds a row here. The store app rings for the owner / store manager until someone taps "Done".
create table if not exists public.wa_help (
  id bigserial primary key,
  phone text not null,
  name text,
  note text,
  created_at timestamptz not null default now(),
  done_at timestamptz,
  done_by uuid
);
create index if not exists wa_help_open on public.wa_help (created_at desc) where done_at is null;
alter table public.wa_help enable row level security;
drop policy if exists wa_help_read on public.wa_help;
create policy wa_help_read on public.wa_help for select to authenticated using (public.my_role() in ('owner','staff','manager'));
drop policy if exists wa_help_done on public.wa_help;
create policy wa_help_done on public.wa_help for update to authenticated using (public.my_role() in ('owner','staff','manager')) with check (public.my_role() in ('owner','staff','manager'));
revoke all on public.wa_help from anon;
grant select, update (done_at, done_by) on public.wa_help to authenticated;
grant all on public.wa_help to service_role;
grant usage, select on sequence public.wa_help_id_seq to service_role;
select 'TAMANNA_STEP33_OK' as result;
