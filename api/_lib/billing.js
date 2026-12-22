// ============================================================
// BILLING HELPERS (shared by api/stripe/*)
// ============================================================
// Files under api/_lib are not deployed as endpoints (leading "_").
//
// Talks to Stripe's REST API with fetch (no SDK dependency) and to
// Supabase two ways:
//   - with the caller's own token, to prove who they are;
//   - with the SERVICE ROLE key, only to write goalie_access after a
//     verified Stripe event. The service key never reaches the browser.
//
// Vercel environment variables:
//   STRIPE_SECRET_KEY          sk_test_... / sk_live_...
//   STRIPE_WEBHOOK_SECRET      whsec_... (from the webhook endpoint)
//   STRIPE_PRICE_IDS           price_...,price_... (plans to offer, in order)
//   SUPABASE_SERVICE_ROLE_KEY  Supabase -> Project Settings -> API keys
//   SITE_URL                   https://goalieiqanalytics.com

import crypto from "crypto";
import { SUPABASE_URL, SUPABASE_ANON_KEY, verifyUser } from "./supabase.js";

export { SUPABASE_URL, SUPABASE_ANON_KEY, verifyUser };

// Keep access for a couple of days past the billing date so a renewal
// that's a few hours late (or a card retry) never locks a goalie out.
const GRACE_SECONDS = 3 * 24 * 60 * 60;

export function stripeConfigured() {
  return !!process.env.STRIPE_SECRET_KEY;
}

export function configuredPriceIds() {
  return String(process.env.STRIPE_PRICE_IDS || "")
    .split(",")
    .map(s => s.trim())
    .filter(Boolean);
}

// Where Stripe sends people back to. Never built from request headers:
// a forged Host / X-Forwarded-Host would otherwise turn checkout and
// the billing portal into a redirect to someone else's site.
// The browser may say which of OUR domains it is on (so a goalie who
// signed in on netrixapp.com comes back to netrixapp.com, where their
// session lives), but only a domain from this fixed list is accepted.
const OWN_SITES = [
  "https://netrixapp.com", "https://www.netrixapp.com",
  "https://goalieiqanalytics.com", "https://www.goalieiqanalytics.com",
];

export function siteUrl(origin) {
  const wanted = String(origin || "").trim().replace(/\/+$/, "").toLowerCase();
  if (OWN_SITES.includes(wanted)) return wanted;
  const fromEnv = String(process.env.SITE_URL || "").trim().replace(/\/+$/, "");
  return /^https:\/\/[\w.-]+$/.test(fromEnv) ? fromEnv : "https://www.goalieiqanalytics.com";
}

// What a Stripe product is worth. Product metadata "credits" is a number
// of games (3, 6, 10, or 1 for a single game), or "unlimited" (Coach).
export function productCredits(product) {
  const raw = product && product.metadata && product.metadata.credits;
  if (String(raw || "").toLowerCase() === "unlimited") return { unlimited: true, games: 0 };
  const games = parseInt(raw || "0", 10) || 0;
  return { unlimited: false, games };
}

// Stripe wants application/x-www-form-urlencoded with bracketed keys:
// { line_items: [{ price: "p", quantity: 1 }] } -> line_items[0][price]=p&...
export function encodeForm(obj, prefix = "", out = []) {
  for (const [key, value] of Object.entries(obj)) {
    if (value === undefined || value === null) continue;
    const name = prefix ? `${prefix}[${key}]` : key;
    if (Array.isArray(value)) {
      value.forEach((item, i) => {
        if (item !== null && typeof item === "object") {
          encodeForm(item, `${name}[${i}]`, out);
        } else {
          out.push(`${encodeURIComponent(`${name}[${i}]`)}=${encodeURIComponent(item)}`);
        }
      });
    } else if (typeof value === "object") {
      encodeForm(value, name, out);
    } else {
      out.push(`${encodeURIComponent(name)}=${encodeURIComponent(value)}`);
    }
  }
  return out.join("&");
}

export async function stripe(method, path, params) {
  const url = `https://api.stripe.com/v1${path}`;
  const opts = {
    method,
    headers: {
      Authorization: `Bearer ${process.env.STRIPE_SECRET_KEY}`,
    },
  };
  let finalUrl = url;
  if (params && method === "GET") {
    finalUrl += (url.includes("?") ? "&" : "?") + encodeForm(params);
  } else if (params) {
    opts.headers["Content-Type"] = "application/x-www-form-urlencoded";
    opts.body = encodeForm(params);
  }
  const res = await fetch(finalUrl, opts);
  const data = await res.json();
  if (!res.ok) {
    const msg = data && data.error && data.error.message ? data.error.message : `Stripe error ${res.status}`;
    throw new Error(msg);
  }
  return data;
}


function serviceHeaders(extra = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  return { apikey: key, Authorization: `Bearer ${key}`, ...extra };
}

export async function serviceSelect(table, query) {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/${encodeURIComponent(table)}?${query}`, {
    headers: serviceHeaders(),
  });
  if (!res.ok) throw new Error(`Supabase ${res.status} reading ${table}`);
  return res.json();
}

export async function getAccessRow(userId) {
  const rows = await serviceSelect("goalie_access", `select=*&user_id=eq.${encodeURIComponent(userId)}`);
  return rows[0] || null;
}

export async function getProfile(userId) {
  const rows = await serviceSelect("profiles", `select=id,role,full_name&id=eq.${encodeURIComponent(userId)}`);
  return rows[0] || null;
}

export async function upsertAccess(row) {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/goalie_access?on_conflict=user_id`, {
    method: "POST",
    headers: serviceHeaders({
      "Content-Type": "application/json",
      Prefer: "resolution=merge-duplicates,return=minimal",
    }),
    body: JSON.stringify({ ...row, updated_at: new Date().toISOString() }),
  });
  if (!res.ok) {
    throw new Error(`Supabase ${res.status} writing goalie_access: ${await res.text()}`);
  }
}

// Newer Stripe API versions moved current_period_end onto the
// subscription item; older ones have it on the subscription.
function periodEnd(sub) {
  if (sub.current_period_end) return sub.current_period_end;
  const item = sub.items && sub.items.data && sub.items.data[0];
  return item && item.current_period_end ? item.current_period_end : null;
}

// Stripe subscription -> goalie_access fields. Returns null when the
// subscription shouldn't change access yet (e.g. first payment still
// processing), so an incomplete checkout never revokes a free account.
export function accessFromSubscription(sub) {
  const end = periodEnd(sub);
  const until = end ? new Date((end + GRACE_SECONDS) * 1000).toISOString() : null;
  const price = sub.items && sub.items.data && sub.items.data[0] && sub.items.data[0].price;
  // plan = product metadata "tier" (goalie / goalie_plus). The database
  // uses it to decide AI access, so it must be the tier key, not a label.
  const product = price && typeof price.product === "object" ? price.product : null;
  const plan = price
    ? ((product && product.metadata && product.metadata.tier) || price.nickname || (product && product.name) || price.id)
    : null;

  switch (sub.status) {
    case "active":
    case "trialing":
    case "past_due":
      return { status: "active", access_until: until, plan };
    case "canceled":
    case "unpaid":
    case "incomplete_expired":
      return { status: "canceled", access_until: null, plan };
    default: // incomplete, paused
      return null;
  }
}

// Stripe-Signature: t=timestamp,v1=hex(hmac_sha256(secret, `${t}.${rawBody}`))
export function verifyStripeSignature(rawBody, header, secret, toleranceSeconds = 300) {
  if (!header || !secret) return false;
  const parts = Object.fromEntries(
    String(header).split(",").map(kv => {
      const i = kv.indexOf("=");
      return [kv.slice(0, i).trim(), kv.slice(i + 1).trim()];
    }).filter(([k]) => k)
  );
  const signatures = String(header).split(",")
    .map(kv => kv.trim())
    .filter(kv => kv.startsWith("v1="))
    .map(kv => kv.slice(3));
  const t = Number(parts.t);
  if (!t || !signatures.length) return false;
  if (Math.abs(Math.floor(Date.now() / 1000) - t) > toleranceSeconds) return false;
  const expected = crypto.createHmac("sha256", secret).update(`${t}.${rawBody}`, "utf8").digest("hex");
  return signatures.some(sig => {
    const a = Buffer.from(sig, "hex");
    const b = Buffer.from(expected, "hex");
    return a.length === b.length && crypto.timingSafeEqual(a, b);
  });
}

// ---- Admin helpers (service role) ----

export async function serviceRpc(fn, args) {
  const res = await fetch(`${SUPABASE_URL}/rest/v1/rpc/${fn}`, {
    method: "POST",
    headers: serviceHeaders({ "Content-Type": "application/json" }),
    body: JSON.stringify(args || {}),
  });
  const text = await res.text();
  if (!res.ok) throw new Error(`Supabase ${res.status} in ${fn}: ${text}`);
  return text ? JSON.parse(text) : null;
}

export async function deleteAuthUser(userId) {
  const res = await fetch(`${SUPABASE_URL}/auth/v1/admin/users/${encodeURIComponent(userId)}`, {
    method: "DELETE",
    headers: serviceHeaders(),
  });
  if (!res.ok && res.status !== 404) {
    throw new Error(`Supabase ${res.status} deleting login: ${await res.text()}`);
  }
}

// In Stripe TEST mode the test card (4242...) always "pays", so checkout is
// limited to the emails in BILLING_TEST_EMAILS. Live keys: open to everyone.
export function checkoutAllowedFor(email) {
  const key = String(process.env.STRIPE_SECRET_KEY || "");
  if (!key.startsWith("sk_test_") && !key.startsWith("rk_test_")) return true;
  const allowed = String(process.env.BILLING_TEST_EMAILS || "")
    .split(",").map(s => s.trim().toLowerCase()).filter(Boolean);
  return !!email && allowed.includes(String(email).toLowerCase());
}
