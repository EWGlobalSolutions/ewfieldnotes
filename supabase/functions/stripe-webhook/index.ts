// Stripe webhook -> Supabase tier upgrade
// Deploy: supabase functions deploy stripe-webhook --no-verify-jwt
// Secrets needed (supabase secrets set ...):
//   STRIPE_WEBHOOK_SECRET  (from Stripe dashboard webhook endpoint)
//   SUPABASE_URL / SUPABASE_SERVICE_ROLE_KEY are provided automatically.
import { createClient } from "jsr:@supabase/supabase-js@2";

const stripeSecret = Deno.env.get("STRIPE_WEBHOOK_SECRET")!;
const supabase = createClient(
  Deno.env.get("SUPABASE_URL")!,
  Deno.env.get("SUPABASE_SERVICE_ROLE_KEY")!,
);

async function verifyStripeSignature(
  payload: string,
  header: string,
): Promise<boolean> {
  const parts = Object.fromEntries(
    header.split(",").map((p) => p.split("=") as [string, string]),
  );
  const timestamp = parts["t"];
  const signature = parts["v1"];
  if (!timestamp || !signature) return false;
  // Reject events older than 5 minutes (replay protection)
  if (Math.abs(Date.now() / 1000 - Number(timestamp)) > 300) return false;

  const key = await crypto.subtle.importKey(
    "raw",
    new TextEncoder().encode(stripeSecret),
    { name: "HMAC", hash: "SHA-256" },
    false,
    ["sign"],
  );
  const mac = await crypto.subtle.sign(
    "HMAC",
    key,
    new TextEncoder().encode(`${timestamp}.${payload}`),
  );
  const expected = [...new Uint8Array(mac)]
    .map((b) => b.toString(16).padStart(2, "0"))
    .join("");
  return expected === signature;
}

function tierForSession(session: Record<string, unknown>): string | null {
  const metadata = (session.metadata ?? {}) as Record<string, string>;
  if (metadata.tier === "pro" || metadata.tier === "lifetime") {
    return metadata.tier;
  }
  // Fallback by amount: $9.99/mo Pro, $149 Lifetime (cents)
  const amount = session.amount_total as number | undefined;
  if (amount === 14900) return "lifetime";
  if (amount === 999) return "pro";
  return null;
}

Deno.serve(async (req) => {
  const payload = await req.text();
  const signature = req.headers.get("stripe-signature") ?? "";
  if (!(await verifyStripeSignature(payload, signature))) {
    return new Response("Invalid signature", { status: 400 });
  }

  const event = JSON.parse(payload);

  if (event.type === "checkout.session.completed") {
    const session = event.data.object;
    const tier = tierForSession(session);
    const userId = session.client_reference_id as string | null;
    const email = (session.customer_details?.email ??
      session.customer_email) as string | null;
    const customerId = session.customer as string | null;

    if (!tier) {
      console.error("Could not determine tier for session", session.id);
      return new Response("Unknown tier", { status: 200 });
    }

    let query = supabase
      .from("profiles")
      .update({ tier, stripe_customer_id: customerId });
    if (userId) {
      query = query.eq("id", userId);
    } else if (email) {
      query = query.eq("business_email", email.toLowerCase());
    } else {
      console.error("No user id or email on session", session.id);
      return new Response("No account match", { status: 200 });
    }
    const { error } = await query;
    if (error) {
      console.error("Profile update failed", error);
      return new Response("Update failed", { status: 500 });
    }
    console.log(`Upgraded ${userId ?? email} to ${tier}`);
  }

  if (event.type === "customer.subscription.deleted") {
    const customerId = event.data.object.customer as string;
    // Only downgrade Pro subscribers; Lifetime is a one-time payment
    // and has no subscription, so it is never touched here.
    const { error } = await supabase
      .from("profiles")
      .update({ tier: "free" })
      .eq("stripe_customer_id", customerId)
      .eq("tier", "pro");
    if (error) console.error("Downgrade failed", error);
  }

  return new Response("ok", { status: 200 });
});
