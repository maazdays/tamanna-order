# TCM Fresh WhatsApp bot – setup

What the bot sends (nothing else, so customers are never irritated):

1. **Customer messages the shop number** → one reply with the order link (at most once every 12 hours). If they already have an order running, they get its tracking link instead.
2. **Order paid** → "Payment received, order confirmed" with amount, slot and tracking link.
3. **Order out for delivery** → "Out for delivery" with live tracking link.
   (Dashboard → Settings can switch this last one to "Delivered" instead.)

Cost: Meta charges only per message (no monthly fee). Replies to customers: first 1,000 a month free. Order updates: about ₹0.12–0.15 each.

---

## Step 1 – Meta account (owner does this, about 30 minutes)

1. Get a **new SIM number for the bot** (keep 98458 60268 on the normal WhatsApp Business app). The bot number must not be on any WhatsApp app.
2. Go to **developers.facebook.com** → My Apps → Create App → type **Business** → name it "TCM Fresh Bot".
3. In the app, add the product **WhatsApp** → follow "API Setup":
   - Create / pick the Meta Business account "TCM Fresh".
   - **Add phone number** → enter the new SIM number → verify by SMS code.
   - Display name: **TCM Fresh** (Meta reviews the name).
4. Copy the **Phone number ID** (a long number on the API Setup page). Not secret, but keep it.
5. Business settings → Users → **System users** → Add → role Admin → **Generate token** → choose the app, tick `whatsapp_business_messaging` and `whatsapp_business_management`, expiry **Never**. Copy the token (this is secret).
6. WhatsApp → Payment settings → add a card (for the per-message charges).

## Step 2 – Message templates (WhatsApp Manager → Message templates → Create)

Category **Utility**, language **English**. Copy exactly; `{{1}}` etc. are filled in automatically.

**Name:** `tcm_order_confirmed`
```
Hi {{1}}, payment received ✅ Your TCM Fresh order {{2}} of ₹{{3}} is confirmed.
Delivery slot: {{4}}
Track your order: {{5}}
```

**Name:** `tcm_out_for_delivery`
```
Hi {{1}}, your TCM Fresh order {{2}} is out for delivery 🛵
Track the rider live: {{3}}
```

**Name:** `tcm_order_delivered` (only needed if you choose "Delivered" in Settings)
```
Hi {{1}}, your TCM Fresh order {{2}} has been delivered. Thank you!
Rate your order: {{3}}
```

Meta usually approves Utility templates within minutes to a few hours.

## Step 3 – Secrets in Supabase (owner types these, never share them in chat)

Supabase → project → **Edge Functions → Secrets** → add:

| Name | Value |
|---|---|
| `WA_TOKEN` | the System User token from Step 1.5 |
| `WA_PHONE_ID` | the Phone number ID from Step 1.4 |
| `WA_VERIFY` | any word you invent, e.g. `tcmfresh2026` |

## Step 4 – Webhook (so the bot sees incoming messages)

Meta app → WhatsApp → **Configuration** → Webhook → Edit:
- Callback URL: `https://tefofeybcarizgbwngld.supabase.co/functions/v1/wa-bot`
- Verify token: the same word as `WA_VERIFY`
- Click **Verify and save**, then under Webhook fields **subscribe to `messages`**.

## Step 5 – Turn it on

Dashboard → More → Settings → **WhatsApp bot: On** → Save.

Test: message the bot number "hi" from another phone → you should get the order link. Place a test order and mark it paid → you get the confirmation.
