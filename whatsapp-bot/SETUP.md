# TCM Fresh WhatsApp bot – setup (98458 60268, same number as the WhatsApp Business app)

What the bot does (kept cheap – Meta charges ₹0.115 per bot message, first 1,000 chat messages a month free):

1. Customer says "hi" → one reply with a big **Order now** button (tcmfresh.com) + small options:
   1 Order here in chat · 2 Repeat last order · 3 Talk to the shop · 4 Language
2. Order by chat (for elderly / blind customers): tap menus or type numbers, English / ಕನ್ನಡ / हिंदी,
   share location, pick a time, get a **Pay by UPI** button.
3. Only one order update: **"Payment received, order confirmed"**. Out-for-delivery shows on the tracking page (free).
4. Voice note, photo, "Talk to the shop", or you replying from the WhatsApp Business app → the bot stays quiet
   for that customer for 2 hours. Customer can send **0** to get the menu back.

The bot code and database are already live. Only these owner steps are left (about 30 minutes):

---

## Step 1 – YCloud free account and connect the number (coexistence)

1. Update the **WhatsApp Business app** on the shop phone to the latest version (needs 2.24.17 or newer).
2. Go to **ycloud.com** → Sign up (free plan, no card needed) with maaz3062002@gmail.com.
3. In YCloud: **Channels / WhatsApp → Connect → "Connect existing WhatsApp Business App" (Coexistence)**.
4. Log in with Facebook → create or choose the business **TCM Fresh** → enter **+91 98458 60268**.
5. The WhatsApp Business app on the shop phone shows a message / code – confirm it there.
   (Allow chat history sharing if asked – optional.)
6. Wait until YCloud shows the number as **Connected / Active**.

Keep opening the WhatsApp Business app at least once every 13 days, or Meta disconnects the bot.

## Step 2 – Wallet for Meta charges

YCloud → **Billing / Wallet** → add ₹300–500 by UPI or card. (YCloud adds no markup; Meta's charges are taken from here.)

## Step 3 – One message template

YCloud → **WhatsApp → Templates → Create**
- Name: `tcm_order_confirmed`
- Category: **Utility** · Language: **English**
- Body (copy exactly):

```
Hi {{1}}, payment received. Your TCM Fresh order {{2}} of ₹{{3}} is confirmed.
Delivery: {{4}}
Track your order: {{5}}
```

Sample values if asked: `Fatima`, `T0512-1234`, `460`, `Today 5 PM – 7 PM`, `https://tcmfresh.com/pay/`
Submit – Meta usually approves Utility templates within minutes.

## Step 4 – API key and webhook

1. YCloud → **Developers → API Keys** → Create → copy the key (secret – don't share in chat).
2. YCloud → **Developers → Webhooks → Add endpoint**
   - URL: `https://tefofeybcarizgbwngld.supabase.co/functions/v1/wa-bot`
   - Events: `whatsapp.inbound_message.received` and `whatsapp.smb.message.echoes`
   - Save → copy the **signing secret** (starts with `whsec_`).

## Step 5 – Put the 3 secrets in Supabase (type them yourself)

Supabase → project **tamanna-orders** → **Edge Functions → Secrets → Add**:

| Name | Value |
|---|---|
| `YCLOUD_API_KEY` | the API key from Step 4.1 |
| `YCLOUD_WEBHOOK_SECRET` | the signing secret from Step 4.2 |
| `WA_FROM` | `+919845860268` |

## Step 6 – Turn it on

Store app → **More → Settings → WhatsApp bot: On** → Save.

Test from another phone: send "hi" to 98458 60268 → you get the **Order now** button.
Send **1** → order a small item by chat → pay → you get "Payment received".


## AI answers (optional, free)

When a customer types a question ("chicken rate?", "where is my order?", "do you deliver to Panathur?"), the bot answers with AI using your live rates, timings and the customer's order. Complaints, refunds, payment problems and anything it is unsure about are handed to you: it says someone from the shop will reply and stays quiet for 2 hours.

1. Go to **aistudio.google.com** → **Get API key** → **Create API key** (free, no card).
2. Supabase → **Edge Functions → Secrets → Add**: name `GEMINI_API_KEY`, value = the key (type it yourself, never in chat).
3. That's it – the bot uses it on the next message. Remove the secret to switch AI off.

Limits: max 8 AI replies per customer per hour. Note: on Google's free tier, messages may be used by Google to improve its models.
