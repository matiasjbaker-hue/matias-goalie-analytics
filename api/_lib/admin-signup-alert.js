// ============================================================
// POST /api/admin/signup-alert -- "someone just signed up" email
// ============================================================
// The database calls this the moment a new profile is created (trigger
// notify_new_signup, via pg_net). It deliberately trusts NOTHING in the
// request: it finds profiles that haven't been announced yet (created in the
// last 2 days, signup_alerted_at empty), claims them in one atomic update so
// a repeat call can't email twice, and sends the company inbox one email
// each. Calling it again with nothing new sends nothing, so it needs no
// secret and can't be used to spam anyone.

import { SUPABASE_URL } from "./billing.js";

function serviceHeaders(extra = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  return { apikey: key, Authorization: `Bearer ${key}`, ...extra };
}

function oneLine(value, max) {
  return String(value == null ? "" : value).replace(/[\r\n\t]+/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}

function when(iso) {
  try {
    return new Date(iso).toLocaleString("en-CA", {
      timeZone: "America/Toronto", weekday: "short", month: "short", day: "numeric",
      hour: "numeric", minute: "2-digit",
    });
  } catch (e) {
    return String(iso || "");
  }
}

export default async function handler(req, res) {
  if (req.method !== "POST") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }

  let email;
  try {
    email = await import("./email.js");
  } catch (err) {
    console.error(err);
    res.status(503).json({ error: "Email isn't available right now." });
    return;
  }
  if (!email.emailConfigured() || !process.env.SUPABASE_SERVICE_ROLE_KEY) {
    res.status(503).json({ error: "Email isn't configured." });
    return;
  }

  let claimed = [];
  try {
    const since = new Date(Date.now() - 2 * 24 * 3600 * 1000).toISOString();
    // Wait until the goalie has filled in their team and birth year (the app
    // asks on first login, after the account exists), so the email shows
    // them. Coaches only need a team. Anyone still incomplete after 30
    // minutes is announced anyway, with "Not given".
    const patience = new Date(Date.now() - 30 * 60 * 1000).toISOString();
    const ready = `or=(and(team.not.is.null,birth_year.not.is.null),and(team.not.is.null,role.eq.coach),and(team.not.is.null,coach_requested.is.true),created_at.lt.${encodeURIComponent(patience)})`;
    const claim = await fetch(
      `${SUPABASE_URL}/rest/v1/profiles?signup_alerted_at=is.null&created_at=gt.${encodeURIComponent(since)}&${ready}&select=id,full_name,role,coach_requested,heard_from,heard_from_other,team,birth_year,created_at`,
      {
        method: "PATCH",
        headers: serviceHeaders({ "Content-Type": "application/json", Prefer: "return=representation" }),
        body: JSON.stringify({ signup_alerted_at: new Date().toISOString() }),
      }
    );
    if (!claim.ok) throw new Error(`Supabase ${claim.status} claiming signups`);
    claimed = await claim.json();
  } catch (err) {
    console.error("signup-alert claim failed", err);
    res.status(502).json({ error: "Couldn't check for new signups." });
    return;
  }

  if (!claimed.length) {
    res.status(200).json({ sent: 0 });
    return;
  }

  const failed = [];
  let sent = 0;

  for (const p of claimed) {
    try {
      let login = null;
      try { login = await email.getAuthUserEmail(p.id); } catch (e) { /* still announce without it */ }

      const name = oneLine(p.full_name, 80) || "Unnamed";
      const isCoach = p.role === "coach" || !!p.coach_requested;
      const kind = p.role === "coach" ? "coach" : p.coach_requested ? "wants a coach account" : "goalie";
      const heard = oneLine(p.heard_from, 80);
      const heardOther = oneLine(p.heard_from_other, 200);
      const year = new Date().getFullYear();
      const age = p.birth_year ? `${year - p.birth_year} (born ${p.birth_year})` : (isCoach ? "n/a (coach)" : "Not given");

      const rows = [
        ["Name", name],
        ["Account", kind],
        ["Email", login || "unknown"],
        ["Found us through", heard ? heard + (heardOther ? ` (${heardOther})` : "") : "Not given (probably added or invited by an admin)"],
        ["Team / organization", oneLine(p.team, 80) || "Not given"],
        ["Age", age],
        ["Signed up", when(p.created_at)],
      ];

      const text =
        `New signup on NETRIX\n\n` +
        rows.map(([k, v]) => `${k}: ${v}`).join("\n") +
        (isCoach && p.role !== "coach" ? `\n\nThey chose "coach or goalie trainer". Approve it from the goalie list (Make coach).` : "") +
        `\n\nReply to this email to write to them.`;

      const html =
        `<p style="font-size:16px;margin:0 0 12px"><strong>New signup on NETRIX</strong></p>` +
        `<table cellpadding="4" style="border-collapse:collapse;font-size:14px">` +
        rows.map(([k, v]) => `<tr><td style="color:#666;padding-right:14px;vertical-align:top">${email.escapeHtml(k)}</td><td><strong>${email.escapeHtml(v)}</strong></td></tr>`).join("") +
        `</table>` +
        (isCoach && p.role !== "coach" ? `<p>They chose <em>coach or goalie trainer</em>. Approve it from the goalie list (<strong>Make coach</strong>).</p>` : "") +
        `<p style="color:#666">Reply to this email to write to them.</p>`;

      const from = email.fromAddress();
      const transport = await email.makeTransport();
      await transport.sendMail({
        from,
        to: email.contactAddress(),
        replyTo: login && /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(login) ? login : email.contactAddress(),
        subject: `New signup on NETRIX: ${name} (${kind})`,
        text,
        html,
      });
      sent++;
    } catch (err) {
      console.error("signup-alert send failed", p.id, err);
      failed.push(p.id);
    }
  }

  // Put failures back so the next signup (or a retry) announces them.
  if (failed.length) {
    try {
      await fetch(`${SUPABASE_URL}/rest/v1/profiles?id=in.(${failed.map(encodeURIComponent).join(",")})`, {
        method: "PATCH",
        headers: serviceHeaders({ "Content-Type": "application/json", Prefer: "return=minimal" }),
        body: JSON.stringify({ signup_alerted_at: null }),
      });
    } catch (e) {
      console.error("signup-alert unclaim failed", e);
    }
  }

  res.status(200).json({ sent, failed: failed.length });
}
