-- Step 7: payment_received now also returns the customer's phone and a ready SMS text,
-- so the shop phone (MacroDroid) can text the customer "payment received" automatically.
drop function if exists public.payment_received(text, text);
create or replace function public.payment_received(p_secret text, p_text text) returns json
language plpgsql security definer set search_path = public as $$
declare
  v_secret text := (select value from public.settings where key = 'pay_secret');
  v_amt numeric; v_code text; v_ids bigint[]; v_res text; o public.orders;
begin
  if coalesce(v_secret,'') = '' or p_secret is distinct from v_secret then return json_build_object('result','denied'); end if;
  p_text := left(coalesce(p_text,''), 500);
  v_amt := nullif(replace(substring(p_text from '(?:₹|Rs\.?|INR)\s*([0-9,]+(?:\.[0-9]{1,2})?)'), ',', ''), '')::numeric;
  v_code := substring(p_text from '(T[0-9]{4}-[0-9]{4})');

  if v_amt is null then v_res := 'no amount';
  elsif p_text !~* '(received|credited|paid you|added to)' or p_text ~* '(debited|sent to|paid to)' then v_res := 'not an incoming payment';
  else
    select array_agg(id) into v_ids from public.orders
     where not paid and status <> 'cancelled' and amount = v_amt
       and created_at > now() - interval '2 days'
       and (v_code is null or code = v_code);
    if v_ids is null then v_res := 'no matching order';
    elsif array_length(v_ids,1) > 1 then v_res := 'more than one order with this amount';
    else
      update public.orders set paid = true, paid_at = now() where id = v_ids[1] returning * into o;
      v_res := 'paid';
    end if;
  end if;

  insert into public.payment_log(text, amount, order_code, result) values (p_text, v_amt, coalesce(o.code, v_code), v_res);
  if v_res <> 'paid' then return json_build_object('result', v_res); end if;
  return json_build_object('result','paid','code',o.code,'amount',o.amount,'phone',o.phone,
    'sms','Tamanna Chicken: Payment of Rs ' || o.amount || ' received for order ' || o.code || '. Thank you! Delivery: ' || o.slot ||
          '. Track: https://maazdays.github.io/tamanna-order/pay/?o=' || o.code || '&t=' || o.pay_token);
end $$;
revoke all on function public.payment_received(text, text) from public;
grant execute on function public.payment_received(text, text) to anon, authenticated;
select 'TAMANNA_STEP7_OK' as result;
