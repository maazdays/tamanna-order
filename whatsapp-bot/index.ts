// TCM Fresh WhatsApp bot – Supabase Edge Function "wa-bot"
// 1) Customer messages the shop number  -> one reply with the order link (max once every 12 hours per customer)
// 2) Order is paid                       -> "Payment received, order confirmed" (template: tcm_order_confirmed)
// 3) Order is out for delivery           -> "Out for delivery + live tracking" (template: tcm_out_for_delivery)
//    (setting wa_final = 'delivered' sends "Delivered" (template: tcm_order_delivered) instead of step 3)
// Only 3 messages per customer per order – nothing else.
//
// Secrets to add in Supabase -> Edge Functions -> Secrets (the owner adds these, never paste them in chat):
//   WA_TOKEN      permanent access token from Meta (System User token with whatsapp_business_messaging)
//   WA_PHONE_ID   the Phone number ID shown in Meta -> WhatsApp -> API Setup
//   WA_VERIFY     any word you choose; type the same word in Meta's webhook "Verify token" box
// SUPABASE_URL and SUPABASE_SERVICE_ROLE_KEY are provided by Supabase automatically.

import { createClient } from "jsr:@supabase/supabase-js@2";

const ORDER_LINK = "https://maazdays.github.io/tamanna-order/";
const TRACK = (code: string, token: string) =>
  `https://maazdays.github.io/tamanna-order/pay/?o=${encodeURIComponent(code)}&t=${token}`;
const SHOP_CALL = "99458 94378";

const db = createClient(Deno.env.get("SUPABASE_URL")!, Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!, {
  auth: { persistSession: false },
});
const TOKEN = Deno.env.get("WA_TOKEN") ?? "";
const PHONE_ID = Deno.env.get("WA_PHONE_ID") ?? "";
const VERIFY = Deno.env.get("WA_VERIFY") ?? "";

const to91 = (p: string) => {
  const d = (p || "").replace(/\D/g, "").slice(-10);
  return d.length === 10 ? "91" + d : "";
};
const first = (n: string) => (n || "").trim().split(/\s+/)[0] || "there";

async function wa(body: Record<string, unknown>) {
  const r = await fetch(`https://graph.facebook.com/v21.0/${PHONE_ID}/messages`, {
    method: "POST",
    headers: { Authorization: `Bearer ${TOKEN}`, "Content-Type": "application/json" },
    body: JSON.stringify({ messaging_product: "whatsapp", ...body }),
  });
  const j = await r.json().catch(() => ({}));
  if (!r.ok) throw new Error(JSON.stringify(j).slice(0, 400));
  return j;
}
const text = (to: string, body: string) => wa({ to, type: "text", text: { body, preview_url: true } });
const template = (to: string, name: string, params: string[]) =>
  wa({
    to,
    type: "template",
    template: {
      name,
      language: { code: "en" },
      components: [{ type: "body", parameters: params.map((t) => ({ type: "text", text: String(t) })) }],
    },
  });

// ---------- incoming customer messages ----------
async function onIncoming(msg: any, contactName: string) {
  const from = String(msg.from || "");
  const phone = from.slice(-10);
  const body = msg.text?.body ?? msg.button?.text ?? msg.interactive?.button_reply?.title ?? `[${msg.type}]`;
  await db.from("wa_inbox").insert({ phone, name: contactName || null, message: String(body).slice(0, 1000) });

  // reply with the order link at most once every 12 hours, so customers are never flooded
  const { data: last } = await db
    .from("wa_log").select("sent_at").eq("phone", phone).eq("kind", "link")
    .gte("sent_at", new Date(Date.now() - 12 * 3600e3).toISOString()).limit(1);
  if (last && last.length) return;

  // an order already in progress? send its tracking link instead of the order link
  const { data: open } = await db
    .from("orders").select("code,pay_token,status")
    .eq("phone", phone).in("status", ["new", "confirmed", "out_for_delivery"])
    .order("created_at", { ascending: false }).limit(1);

  const hi = `Hi ${first(contactName)}! 👋 Welcome to TCM Fresh – fresh chicken, mutton & eggs, cut after you order.`;
  const reply = open && open.length
    ? `${hi}\n\nYour order ${open[0].code} is in progress. Track it here:\n${TRACK(open[0].code, open[0].pay_token)}\n\nNeed help? Call ${SHOP_CALL}`
    : `${hi}\n\n🛒 Order here (takes 1 minute):\n${ORDER_LINK}\n\nFree delivery in Bhoganahalli · Minimum 1 kg · Pay by UPI\nNeed help? Call ${SHOP_CALL}`;
  await text(from, reply);
  await db.from("wa_log").insert({ phone, kind: "link", ok: true });
}

// ---------- order updates (called by the database trigger) ----------
async function onOrderEvent(orderId: number, kind: string) {
  const { data: o } = await db
    .from("orders").select("id,code,name,phone,amount,slot,pay_token,status,paid")
    .eq("id", orderId).maybeSingle();
  if (!o) return { skipped: "no order" };
  const to = to91(o.phone);
  if (!to) return { skipped: "bad phone" };

  // never send the same update twice
  const { data: done } = await db.from("wa_log").select("id").eq("order_id", o.id).eq("kind", kind).eq("ok", true).limit(1);
  if (done && done.length) return { skipped: "already sent" };

  const track = TRACK(o.code, o.pay_token);
  let name = "", params: string[] = [];
  if (kind === "paid") {
    name = "tcm_order_confirmed";
    params = [first(o.name), o.code, String(Math.round(Number(o.amount || 0))), o.slot || "your slot", track];
  } else if (kind === "ofd") {
    name = "tcm_out_for_delivery";
    params = [first(o.name), o.code, track];
  } else if (kind === "delivered") {
    name = "tcm_order_delivered";
    params = [first(o.name), o.code, track];
  } else return { skipped: "unknown kind" };

  try {
    await template(to, name, params);
    await db.from("wa_log").insert({ phone: o.phone, order_id: o.id, kind, ok: true });
    return { sent: kind };
  } catch (e) {
    await db.from("wa_log").insert({ phone: o.phone, order_id: o.id, kind, ok: false, error: String(e).slice(0, 500) });
    return { error: String(e) };
  }
}

Deno.serve(async (req) => {
  const url = new URL(req.url);

  // Meta webhook verification
  if (req.method === "GET") {
    if (url.searchParams.get("hub.mode") === "subscribe" && VERIFY && url.searchParams.get("hub.verify_token") === VERIFY) {
      return new Response(url.searchParams.get("hub.challenge") ?? "", { status: 200 });
    }
    return new Response("TCM Fresh bot", { status: 200 });
  }
  if (req.method !== "POST") return new Response("ok");

  const body = await req.json().catch(() => ({}));

  // database trigger call: { order_id, kind }
  if (body && body.order_id && body.kind) {
    const r = await onOrderEvent(Number(body.order_id), String(body.kind));
    return Response.json(r);
  }

  // Meta webhook: incoming messages
  try {
    for (const entry of body.entry ?? []) {
      for (const ch of entry.changes ?? []) {
        const v = ch.value ?? {};
        const name = v.contacts?.[0]?.profile?.name ?? "";
        for (const m of v.messages ?? []) await onIncoming(m, name);
      }
    }
  } catch (e) {
    console.error("incoming error", e);
  }
  return new Response("ok"); // always 200 so Meta does not retry endlessly
});
