// ============================================================
// POST /api/admin/film-upload -- "a game was uploaded on the site"
// ============================================================
// The same inbox email a pasted film link sends (submit-film-link.js), for
// film uploaded straight to NETRIX. The browser calls this once the files are
// saved. Body: { accessToken, videoId, fileCount? }.
//
// Only the goalie who owns the upload, or their coach, may trigger it; an
// admin uploading is not emailed (that is you). Never blocks the upload:
// the client ignores failures.

import { verifyUser, getProfile, SUPABASE_URL } from "./billing.js";
import { callerRole, callerCoachesGoalie, UUID_RE } from "./supabase.js";

function serviceHeaders(extra = {}) {
  const key = process.env.SUPABASE_SERVICE_ROLE_KEY;
  return { apikey: key, Authorization: `Bearer ${key}`, ...extra };
}

function oneLine(value, max) {
  return String(value == null ? "" : value).replace(/[\r\n\t]+/g, " ").replace(/\s+/g, " ").trim().slice(0, max);
}

async function rest(path) {
  const r = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, { headers: serviceHeaders() });
  if (!r.ok) return null;
  return r.json();
}

export default async function handler(req, res) {
  if (req.method !== "POST") {
    res.status(405).json({ error: "Method not allowed" });
    return;
  }

  const { accessToken, videoId, fileCount } = req.body || {};
  const vid = Number(videoId);
  if (!accessToken || !Number.isInteger(vid) || vid < 1) {
    res.status(400).json({ error: "Missing accessToken or videoId." });
    return;
  }

  try {
    const user = await verifyUser(accessToken);
    if (!user) {
      res.status(401).json({ error: "Invalid or expired session." });
      return;
    }

    const rows = await rest(`game_videos?select=id,user_id,game_id,requested_game,team_jersey_color,parent_video_id,created_at&id=eq.${vid}`);
    const video = rows && rows[0];
    if (!video || video.parent_video_id) {
      res.status(404).json({ error: "Upload not found." });
      return;
    }

    const role = await callerRole(user.id, accessToken);
    if (role === "admin") {
      res.status(200).json({ sent: false, reason: "admin" });
      return;
    }
    const ownsIt = video.user_id === user.id;
    const coachFor = !ownsIt && UUID_RE.test(String(video.user_id)) && role === "coach" &&
      (await callerCoachesGoalie(user.id, video.user_id, accessToken));
    if (!ownsIt && !coachFor) {
      res.status(403).json({ error: "Not your upload." });
      return;
    }

    // one email per upload, even if the browser calls twice
    if (Date.now() - new Date(video.created_at).getTime() > 6 * 60 * 60 * 1000) {
      res.status(200).json({ sent: false, reason: "old" });
      return;
    }

    let email;
    try {
      email = await import("./email.js");
    } catch (err) {
      console.error(err);
      res.status(200).json({ sent: false });
      return;
    }
    if (!email.emailConfigured()) {
      res.status(200).json({ sent: false });
      return;
    }

    const goalieProfile = await getProfile(video.user_id).catch(() => null);
    const goalieName = oneLine((goalieProfile && goalieProfile.full_name) || "A goalie", 80);
    const callerProfile = coachFor ? await getProfile(user.id).catch(() => null) : null;
    const coachName = oneLine((callerProfile && callerProfile.full_name) || user.email || "A coach", 80);

    let gameText = "Not specified";
    const rg = video.requested_game;
    if (rg && (rg.opponent || rg.date)) {
      gameText = `vs ${oneLine(rg.opponent, 120) || "unknown"} on ${oneLine(rg.date, 20) || "unknown date"}`;
      if (rg.team_goals != null && rg.opponent_goals != null) gameText += ` (final ${Number(rg.team_goals)}-${Number(rg.opponent_goals)})`;
    } else if (video.game_id) {
      const g = await rest(`Games?select=date,opponent&id=eq.${Number(video.game_id)}`);
      if (g && g[0]) gameText = `vs ${oneLine(g[0].opponent, 120) || "unknown"} on ${oneLine(g[0].date, 20) || "unknown date"}`;
    }

    const jersey = oneLine(video.team_jersey_color, 60) || "Not specified";
    const files = Number.isInteger(Number(fileCount)) && Number(fileCount) > 1 ? Number(fileCount) : 1;
    const accountEmail = coachFor ? "" : (user.email || "unknown");

    const who = coachFor
      ? `Coach ${coachName} uploaded game film for ${goalieName} on the site.`
      : `${goalieName} uploaded game film on the site.`;
    const lines = [
      who,
      "",
      `Goalie: ${goalieName}`,
      `Game: ${gameText}`,
      `Team jersey color: ${jersey}`,
      `Files: ${files}`,
      ...(accountEmail ? [`Account email: ${accountEmail}`] : []),
      `Account id: ${video.user_id}`,
      "",
      "The film is already uploaded and waiting in the review queue. Open the review in the admin side to start tagging.",
    ];
    const text = lines.join("\n");
    const h = email.escapeHtml;
    const html =
      `<p>${coachFor
        ? `Coach <strong>${h(coachName)}</strong> uploaded game film for <strong>${h(goalieName)}</strong> on the site.`
        : `<strong>${h(goalieName)}</strong> uploaded game film on the site.`}</p>` +
      `<p>Goalie: ${h(goalieName)}<br>Game: ${h(gameText)}<br>Team jersey color: ${h(jersey)}<br>Files: ${files}` +
      (accountEmail ? `<br>Account email: ${h(accountEmail)}` : "") + `</p>` +
      `<p>The film is already uploaded and waiting in the review queue. Open the review in the admin side to start tagging.</p>`;

    const transport = await email.makeTransport();
    await email.sendInternal(transport, {
      from: email.fromAddress(),
      replyTo: user.email && /^[^\s@]+@[^\s@]+\.[^\s@]{2,}$/.test(user.email) ? user.email : email.contactAddress(),
      subject: coachFor ? `Film uploaded by Coach ${coachName} for ${goalieName}` : `Film uploaded by ${goalieName}`,
      text,
      html,
    });

    res.status(200).json({ sent: true });
  } catch (error) {
    console.error(error);
    res.status(200).json({ sent: false });
  }
}
