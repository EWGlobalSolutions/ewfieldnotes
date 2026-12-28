# FieldNotes AI

Offline-first AI field notes & estimate generator for tradespeople.
Live at https://ew-fieldnotes.pages.dev (Flutter web on Cloudflare Pages).

## Features
- Voice capture -> AI-parsed estimate line items (bring-your-own OpenAI key, local fallback)
- Offline-first storage with Supabase sync
- PDF estimate generation and sharing
- Free tier: 5 quotes/month. Pro $9.99/mo, Lifetime $149 via Stripe payment links

## Billing setup (required for upgrades to work)
1. Run `supabase/001_initial_schema.sql`, then `supabase/002_tier_protection.sql`
   in the Supabase SQL editor. 002 prevents users from upgrading their own tier.
2. Deploy the webhook: `supabase functions deploy stripe-webhook --no-verify-jwt`
3. In Stripe, add a webhook endpoint pointing at the function URL, subscribed to
   `checkout.session.completed` and `customer.subscription.deleted`.
4. Set the signing secret: `supabase secrets set STRIPE_WEBHOOK_SECRET=whsec_...`
5. On each Stripe payment link, add metadata `tier=pro` or `tier=lifetime`
   (the webhook falls back to matching by amount if metadata is missing).
6. Verify each payment link in `lib/billing_config.dart` matches its product/price.

Checkout links carry the Supabase user id as `client_reference_id`, so the
webhook upgrades the right account automatically after payment.

## Development
```
flutter pub get
flutter run -d chrome
flutter build web   # upload build/web to Cloudflare Pages
```
