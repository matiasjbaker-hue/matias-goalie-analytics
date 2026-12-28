// ============================================================
// POST /api/admin/film-link -- a goalie sends a link to their game film
// ============================================================
// For goalies whose film lives in Google Drive, Dropbox, Hudl, YouTube
// and so on (a phone's file picker can't reliably upload a multi-GB
// game). They paste a link and the company inbox gets an email with
// everything needed to upload it for them from the admin side.
//
// Body: { accessToken, url, note?, game?, jerseyColor? }
// Any signed-in user may call this (despite the /admin URL: the admin
// dispatcher is only a function-count workaround, see [action].js), so
// every field is validated and length-limited here. Nothing is stored;
// the email is the record.

import { verifyUser, getProfile, SUPABASE_URL } from "./billing.js";

function serviceHeaders(extra = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  return { apikey: key, Authorization: `Bearer ${key}`, ...extra };
}

const MAX_URL = 600;

// single line, trimmed, length-limited: safe for a subject or a label
function oneLine(value, max) {
  return String(value == null ? "" : value).replace(/[\r\n\t]+/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}

function cleanUrl(value) {
  const raw = String(value == null ? "" : value).trim();
  if (!raw || raw.length > MAX_URL || /\s/.test(raw)) return null;
  let parsed;
  try {
    parsed = new URL(raw);
  } catch (e) {
    return null;
  }
  if (parsed.protocol !== "https:" && parsed.protocol !== "http:") return null;
  if (!parsed.hostname.includes(".")) return null;
  return parsed.toString();
}

export default async function handler(req, res) {
  if (req.method !== "POST") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }

  const { accessToken, url, note, game, jerseyColor, goalie, opponent, date, updateId } = req.body || {};

  if (!accessToken) {
    res.status(400).json({ error: "Missing accessToken." });
    return;
  }

  // Fixing the game details of a link already sent (own rows only).
  if (updateId != null) {
    await updateLink(req, res, { accessToken, updateId, opponent, date });
    return;
  }

  const link = cleanUrl(url);
  if (!link) {
    res.status(400).json({ error: "Paste the full link to your film (it should start with https://)." });
    return;
  }

  let email;
  try {
    email = await import("./email.js");
  } catch (err) {
    console.error(err);
    res.status(503).json({ error: "Sending links isn't available right now. Please email the link to matias@netrixapp.com." });
    return;
  }

  try {
    const user = await verifyUser(accessToken);
    if (!user) {
      res.status(401).json({ error: "Invalid or expired session. Refresh the page and sign in again." });
      return;
    }

    if (!email.emailConfigured()) {
      res.status(503).json({ error: "Sending links isn't available right now. Please email the link to matias@netrixapp.com." });
      return;
    }

    let profile = null;
    try {
      profile = await getProfile(user.id);
    } catch (e) {
      // the name is a convenience; the email still goes out without it
    }

    const name = oneLine((profile && profile.full_name) || (user.user_metadata && (user.user_metadata.name || user.user_metadata.full_name)) || user.email || "A goalie", 80);
    const gameText = oneLine(game, 200) || "Not specified";
    const jersey = oneLine(jerseyColor, 60) || "Not specified";
    const noteText = String(note == null ? "" : note).replace(/\r/g, "").trim().slice(0, 1000);

    const forGoalie = oneLine(goalie, 80);

    // Keep a record so it shows under "Your uploads" and the date can be fixed.
    const dateOk = /^\d{4}-\d{2}-\d{2}$/.test(String(date || "")) ? String(date) : null;
    let linkId = null;
    try {
      const ins = await fetch(`${SUPABASE_URL}/rest/v1/film_links`, {
        method: "POST",
        headers: serviceHeaders({ "Content-Type": "application/json", Prefer: "return=representation" }),
        body: JSON.stringify({
          user_id: user.id, url: link, game_text: gameText, opponent: oneLine(opponent, 120) || null,
          game_date: dateOk, jersey: jersey === "Not specified" ? null : jersey, goalie_name: forGoalie || null,
        }),
      });
      const rows = ins.ok ? await ins.json() : null;
      linkId = rows && rows[0] ? rows[0].id : null;
    } catch (e) {
      console.error("film link not saved", e);
    }

    const who = forGoalie ? `Coach ${name} sent a link to ${forGoalie}'s game film.` : `${name} sent a link to their game film.`;
    const lines = [
      who,
      "",
      `Link: ${link}`,
      ...(forGoalie ? [`Goalie: ${forGoalie}`] : []),
      `Game: ${gameText}`,
      `Team jersey color: ${jersey}`,
      `Account email: ${user.email || "unknown"}`,
      `Account id: ${user.id}`,
    ];
    if (noteText) lines.push("", "Note:", noteText);
    lines.push(
      "",
      "Check the link opens (Drive/Dropbox links need to be shared so anyone with the link can view), then upload the film for them from Add Game as admin.",
    );
    const text = lines.join("\n");

    const html =
      (forGoalie
        ? `<p>Coach <strong>${email.escapeHtml(name)}</strong> sent a link to <strong>${email.escapeHtml(forGoalie)}</strong>'s game film.</p>`
        : `<p><strong>${email.escapeHtml(name)}</strong> sent a link to their game film.</p>`) +
      `<p>Link: <a href="${email.escapeHtml(link)}">${email.escapeHtml(link)}</a><br>` +
      (forGoalie ? `Goalie: ${email.escapeHtml(forGoalie)}<br>` : "") +
      `Game: ${email.escapeHtml(gameText)}<br>` +
      `Team jersey color: ${email.escapeHtml(jersey)}<br>` +
      `Account email: ${email.escapeHtml(user.email || "unknown")}</p>` +
      (noteText ? `<p>Note:<br>${email.escapeHtml(noteText).replace(/\n/g, "<br>")}</p>` : "") +
      `<p>Check the link opens (Drive/Dropbox links need to be shared so anyone with the link can view), then upload the film for them from Add Game as admin.</p>`;

    const from = email.fromAddress();
    const transport = await email.makeTransport();

    await email.sendInternal(transport, {
      from,
      replyTo: user.email && /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(user.email) ? user.email : email.contactAddress(),
      subject: forGoalie ? `Film link from Coach ${name} for ${forGoalie}` : `Film link from ${name}`,
      text,
      html,
    });

    res.status(200).json({ sent: true, id: linkId });
  } catch (error) {
    console.error(error);
    res.status(502).json({ error: "Couldn't send your link. Please email it to matias@netrixapp.com instead." });
  }
}


// A goalie fixes the opponent/date of a link they sent. Only their own row;
// the company inbox gets an email so the game is created with the right date.
async function updateLink(req, res, { accessToken, updateId, opponent, date }) {
  try {
    const user = await verifyUser(accessToken);
    if (!user) {
      res.status(401).json({ error: "Invalid or expired session. Refresh the page and sign in again." });
      return;
    }
    const id = Number(updateId);
    const dateOk = /^\d{4}-\d{2}-\d{2}$/.test(String(date || "")) ? String(date) : null;
    const opp = oneLine(opponent, 120);
    if (!Number.isInteger(id) || !dateOk || !opp) {
      res.status(400).json({ error: "Enter the opponent and the game date." });
      return;
    }
    // Read what's saved now, so an unchanged "Save" doesn't send a second,
    // identical email, and a real change can say what it was before.
    let before = null;
    try {
      const cur = await fetch(`${SUPABASE_URL}/rest/v1/film_links?id=eq.${id}&user_id=eq.${encodeURIComponent(user.id)}&select=opponent,game_date,game_text`, { headers: serviceHeaders() });
      const curRows = cur.ok ? await cur.json() : [];
      before = curRows[0] || null;
    } catch (e) { /* fall through: treat as changed */ }
    const unchanged = !!before && String(before.opponent || "").trim().toLowerCase() === opp.toLowerCase() && String(before.game_date || "") === dateOk;
    const patch = await fetch(`${SUPABASE_URL}/rest/v1/film_links?id=eq.${id}&user_id=eq.${encodeURIComponent(user.id)}`, {
      method: "PATCH",
      headers: serviceHeaders({ "Content-Type": "application/json", Prefer: "return=representation" }),
      body: JSON.stringify({ opponent: opp, game_date: dateOk, game_text: `New game vs ${opp} on ${dateOk}`, updated_at: new Date().toISOString() }),
    });
    const rows = patch.ok ? await patch.json() : [];
    if (!rows.length) {
      res.status(404).json({ error: "Couldn't find that link." });
      return;
    }
    const row = rows[0];
    if (unchanged) {
      res.status(200).json({ updated: true });
      return;
    }
    try {
      const email = await import("./email.js");
      if (email.emailConfigured()) {
        let profile = null;
        try { profile = await getProfile(user.id); } catch (e) { /* name is optional */ }
        const name = oneLine((profile && profile.full_name) || user.email || "A goalie", 80);
        const was = before && before.game_text ? `Was: ${before.game_text}\n` : "";
        const text = `${name} changed the game details on a film link they sent.\n\n${was}New details: ${row.game_text}\nLink: ${row.url}\nAccount email: ${user.email || "unknown"}\n\nUse these details when you add the game.`;
        const html = `<p><strong>${email.escapeHtml(name)}</strong> changed the game details on a film link they sent.</p><p>${before && before.game_text ? `Was: ${email.escapeHtml(before.game_text)}<br>` : ""}New details: <strong>${email.escapeHtml(row.game_text)}</strong><br>Link: <a href="${email.escapeHtml(row.url)}">${email.escapeHtml(row.url)}</a><br>Account email: ${email.escapeHtml(user.email || "unknown")}</p><p>Use these details when you add the game.</p>`;
        await email.sendInternal(await email.makeTransport(), {
          from: email.fromAddress(),
          replyTo: user.email || email.contactAddress(),
          subject: `Updated film link details from ${name}`,
          text, html,
        });
      }
    } catch (e) {
      console.error("film link update email failed", e);
    }
    res.status(200).json({ updated: true });
  } catch (error) {
    console.error(error);
    res.status(502).json({ error: "Couldn't save the change. Please try again." });
  }
}
