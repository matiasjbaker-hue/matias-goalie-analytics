// ============================================================
// POST /api/stripe/checkout -- start a purchase
// ============================================================
// Body: { accessToken, priceId, origin? }. The buyer is identified from
// their own Supabase session, never from anything else in the request.
// A recurring price opens a monthly subscription (Starter / Pro / Elite
// for goalies, Coach for coaches); a one-time price buys games.
// Games and access are added later by the webhook, only after Stripe
// confirms the payment.

import {
  stripe, stripeConfigured, configuredPriceIds, siteUrl,
  verifyUser, getProfile, getAccessRow, checkoutAllowedFor, productCredits,
} from "../_lib/billing.js";

export default async function handler(req, res) {
  if (req.method !== "POST") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }

  if (!stripeConfigured() || !process.env.SUPABASE_SERVICE_ROLE_KEY) {
    res.status(503).json({ error: "Payments aren't set up yet." });
    return;
  }

  const { accessToken, priceId, origin } = req.body || {};

  if (!configuredPriceIds().includes(priceId)) {
    res.status(400).json({ error: "Unknown plan." });
    return;
  }

  try {
    const user = await verifyUser(accessToken);
    if (!user) {
      res.status(401).json({ error: "Invalid or expired session." });
      return;
    }

    if (!checkoutAllowedFor(user.email)) {
      res.status(403).json({ error: "Online payments open soon. Start with your free game for now, or request access." });
      return;
    }

    const profile = await getProfile(user.id);
    if (!profile || (profile.role !== "goalie" && profile.role !== "coach")) {
      res.status(403).json({ error: "Only goalie and coach accounts can buy a plan." });
      return;
    }

    const price = await stripe("GET", `/prices/${encodeURIComponent(priceId)}`, { expand: ["product"] });
    if (!price.active) {
      res.status(400).json({ error: "That plan isn't available anymore." });
      return;
    }
    const recurring = !!price.recurring;
    const { unlimited } = productCredits(price.product);

    // Coach plan: coaches only. Everything else: goalies only (a coach's
    // games are still added by Matias, as before).
    if (unlimited !== (profile.role === "coach")) {
      res.status(403).json({ error: unlimited ? "The Coach plan is for coach accounts." : "Coaches choose the Coach plan." });
      return;
    }

    const existing = await getAccessRow(user.id);

    // One monthly plan at a time. Changing plans happens in Billing.
    if (recurring && existing && existing.stripe_customer_id) {
      const subs = await stripe("GET", "/subscriptions", { customer: existing.stripe_customer_id, status: "all", limit: 20 });
      const live = (subs.data || []).some(sub => ["active", "trialing", "past_due"].includes(sub.status));
      if (live) {
        res.status(409).json({ error: "You already have a monthly plan. Use Billing to change or cancel it." });
        return;
      }
    }

    const site = siteUrl(origin);

    const params = {
      mode: recurring ? "subscription" : "payment",
      line_items: [{ price: priceId, quantity: 1 }],
      success_url: `${site}/?checkout=success`,
      cancel_url: `${site}/?checkout=cancel`,
      client_reference_id: user.id,
      metadata: { user_id: user.id },
      allow_promotion_codes: "true",
    };

    if (recurring) {
      params.subscription_data = { metadata: { user_id: user.id } };
    } else {
      params.payment_intent_data = { metadata: { user_id: user.id } };
      params.invoice_creation = { enabled: "true" }; // receipt + history in Billing
    }

    if (existing && existing.stripe_customer_id) {
      params.customer = existing.stripe_customer_id;
    } else {
      if (!recurring) params.customer_creation = "always"; // subscriptions always make one
      if (user.email) params.customer_email = user.email;
    }

    const session = await stripe("POST", "/checkout/sessions", params);
    res.status(200).json({ url: session.url });
  } catch (error) {
    console.error(error);
    res.status(500).json({ error: "Could not start checkout." });
  }
}
