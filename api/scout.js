// ============================================================
// SCOUT PROFILE: public page + owner settings (one function)
// ============================================================
//   GET  /api/scout?slug=...   (also served at /p/:slug) the public page
//   POST /api/scout            signed-in goalie reads/saves their settings
// Numbers are computed here from the goalie's tagged games with the
// service key, so the page can't be edited by the goalie.

import { SUPABASE_URL, verifyUser, callerHasAccess, sendServerError } from "./_lib/supabase.js";

export const MIN_GAMES = 5;
const SLUG_RE = /^[a-z0-9-]{3,60}$/;
const EMAIL_RE = /^[^\s@<>"]+@[^\s@<>"]+\.[^\s@<>"]+$/;

function svcKey() { return process.env.SUPABASE_SERVICE_ROLE_KEY; }

async function svc(path, init = {}) {
  const key = svcKey();
  if (!key) throw new Error("SUPABASE_SERVICE_ROLE_KEY is not set");
  const res = await fetch(`${SUPABASE_URL}/rest/v1/${path}`, {
    ...init,
    headers: { apikey: key, Authorization: `Bearer ${key}`, "Content-Type": "application/json", ...(init.headers || {}) },
  });
  if (!res.ok) throw new Error(`Supabase ${path.split("?")[0]} failed: ${res.status} ${await res.text()}`);
  const text = await res.text();
  return text ? JSON.parse(text) : [];
}

const esc = v => String(v ?? "").replace(/[&<>"']/g, c => ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" }[c]));
const n = v => (Number.isFinite(Number(v)) ? Number(v) : 0);
const seasonKey = s => String(s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");

function slugify(name) {
  const base = String(name || "goalie").toLowerCase().normalize("NFKD").replace(/[^a-z0-9]+/g, "-").replace(/^-+|-+$/g, "").slice(0, 40) || "goalie";
  const rand = Math.random().toString(36).slice(2, 6);
  return `${base}-${rand}`;
}

// A game counts as verified when NETRIX reviewed it from uploaded film
// (an approved, uploaded game_videos row). Typed-in games don't count.
async function verifiedGames(userId) {
  const games = await svc(`Games?select=id,season,date,opponent,result,shots_against,goals_against,minutes_played,game_length,shutout&user_id=eq.${userId}&order=date.desc.nullslast&limit=1000`);
  if (!games.length) return [];
  const ids = games.map(g => g.id).filter(Number.isFinite);
  const vids = await svc(`game_videos?select=game_id&game_id=in.(${ids.join(",")})&status=eq.uploaded&review_status=eq.approved&limit=5000`);
  const ok = new Set(vids.map(v => v.game_id));
  return games.filter(g => ok.has(g.id));
}

// ---------------- stats ----------------

export function computeStats(games, shots) {
  const gp = games.length;
  const sa = games.reduce((a, g) => a + n(g.shots_against), 0);
  const ga = games.reduce((a, g) => a + n(g.goals_against), 0);
  // Same rule as the app: minutes are scaled to a 60-minute game so short-game leagues aren't penalised.
  const mins = games.reduce((a, g) => {
    const m = g.minutes_played != null && n(g.minutes_played) > 0 ? n(g.minutes_played) : 60;
    const len = n(g.game_length) > 0 ? n(g.game_length) : 60;
    return a + (m * 60) / len;
  }, 0);
  const w = games.filter(g => g.result === "W").length;
  const l = games.filter(g => g.result === "L").length;
  const t = games.filter(g => g.result === "T" || g.result === "OT" || g.result === "OTL" || g.result === "SOL").length;
  const so = games.filter(g => g.shutout).length;
  const tagged = shots.length;
  const xg = shots.reduce((a, s) => a + n(s.xg), 0);
  const goalsTagged = shots.filter(s => String(s.outcome || "").toLowerCase().startsWith("goal")).length;
  const covered = sa > 0 && tagged >= sa * 0.85;
  const hd = shots.filter(s => n(s.xg) >= 0.15);
  const hdGoals = hd.filter(s => String(s.outcome || "").toLowerCase().startsWith("goal")).length;
  return {
    gp, sa, ga, w, l, t, so, tagged, covered,
    svPct: sa ? (sa - ga) / sa : null,
    gaa: mins ? (ga * 60) / mins : null,
    gsax: covered ? xg - goalsTagged : null,
    xsv: covered && tagged ? 1 - xg / tagged : null,
    hdN: hd.length,
    hdSv: hd.length >= 10 ? (hd.length - hdGoals) / hd.length : null,
  };
}

// ---------------- page ----------------

const RINK = `<defs><clipPath id="rk"><path d="M -42.5 -1 L 42.5 -1 L 42.5 47 A 28 28 0 0 1 14.5 75 L -14.5 75 A 28 28 0 0 1 -42.5 47 Z"/></clipPath></defs><path d="M -42.5 -1 L 42.5 -1 L 42.5 47 A 28 28 0 0 1 14.5 75 L -14.5 75 A 28 28 0 0 1 -42.5 47 Z" fill="#FCFDFC" stroke="#0A1633" stroke-width="0.8"/><g clip-path="url(#rk)"><rect x="-42.5" y="-0.5" width="85" height="1" fill="#1F5FBF"/><line x1="-42.5" y1="64" x2="42.5" y2="64" stroke="#C8102E" stroke-width="0.5"/><circle cx="-22" cy="44" r="15" fill="none" stroke="#C8102E" stroke-width="0.4"/><circle cx="-22" cy="44" r="1" fill="#C8102E"/><line x1="-7" y1="41" x2="-5" y2="41" stroke="#C8102E" stroke-width="0.35"/><line x1="-7" y1="47" x2="-5" y2="47" stroke="#C8102E" stroke-width="0.35"/><line x1="-37" y1="41" x2="-39" y2="41" stroke="#C8102E" stroke-width="0.35"/><line x1="-37" y1="47" x2="-39" y2="47" stroke="#C8102E" stroke-width="0.35"/><circle cx="22" cy="44" r="15" fill="none" stroke="#C8102E" stroke-width="0.4"/><circle cx="22" cy="44" r="1" fill="#C8102E"/><line x1="7" y1="41" x2="5" y2="41" stroke="#C8102E" stroke-width="0.35"/><line x1="7" y1="47" x2="5" y2="47" stroke="#C8102E" stroke-width="0.35"/><line x1="37" y1="41" x2="39" y2="41" stroke="#C8102E" stroke-width="0.35"/><line x1="37" y1="47" x2="39" y2="47" stroke="#C8102E" stroke-width="0.35"/><path d="M -6 64 A 6 6 0 0 1 6 64 Z" fill="rgba(70,140,220,.32)" stroke="#C8102E" stroke-width="0.4"/><rect x="-3" y="64" width="6" height="3.3" fill="rgba(18,20,18,.05)" stroke="#C8102E" stroke-width="0.4"/></g>`;

function shotMapSvg(shots) {
  const pts = shots.filter(s => s.loc_x != null && s.loc_y != null);
  const f = v => Number(v).toFixed(1);
  const saves = pts.filter(s => !String(s.outcome || "").toLowerCase().startsWith("goal"))
    .map(s => `<circle cx="${f(s.loc_x)}" cy="${f(64 - n(s.loc_y))}" r="1" fill="rgba(30,63,168,.55)" stroke="#FFF" stroke-width="0.25"/>`).join("");
  const goals = pts.filter(s => String(s.outcome || "").toLowerCase().startsWith("goal"))
    .map(s => `<circle cx="${f(s.loc_x)}" cy="${f(64 - n(s.loc_y))}" r="1.8" fill="#FF6B7A" stroke="#0A1633" stroke-width="0.6" stroke-dasharray="1.2 .7"/><circle cx="${f(s.loc_x)}" cy="${f(64 - n(s.loc_y))}" r=".7" fill="#0A1633"/>`).join("");
  return { svg: `<svg viewBox="-42.5 -1.5 85 77" xmlns="http://www.w3.org/2000/svg" role="img" aria-label="Shot map: every tagged shot faced, goals marked with red rings">${RINK}${saves}${goals}</svg>`, count: pts.length };
}

const pct = v => (v == null ? "—" : v.toFixed(3).replace(/^0/, ""));
const fix = (v, d = 2) => (v == null ? "—" : v.toFixed(d));
const signed = v => (v == null ? "—" : `${v >= 0 ? "+" : ""}${v.toFixed(2)}`);

function renderPage({ profile, settings, stats, seasons, activeSeason, games, shots }) {
  const map = shotMapSvg(shots);
  const name = esc(profile.full_name || "Goalie");
  const bits = [];
  if (profile.team) bits.push(esc(profile.team));
  const lvl = [profile.level, profile.league].filter(Boolean).map(esc).join(" · ");
  if (lvl) bits.push(lvl);
  if (settings.show_birth_year && profile.birth_year) bits.push(`Born ${esc(profile.birth_year)}`);
  const phys = [];
  if (settings.show_physical) {
    if (profile.catches) phys.push(`Catches ${esc(profile.catches)}`);
    if (profile.height_in) phys.push(`${Math.floor(profile.height_in / 12)}'${profile.height_in % 12}"`);
    if (profile.weight_lbs) phys.push(`${esc(profile.weight_lbs)} lbs`);
  }
  const base = `/p/${esc(settings.slug)}`;
  const chips = seasons.length > 1
    ? `<nav class="chips" aria-label="Season">${[["", "All games"], ...seasons.map(s => [s.key, s.label])]
        .map(([k, l]) => `<a href="${base}${k ? "?season=" + encodeURIComponent(k) : ""}"${(k || "") === (activeSeason || "") ? ' class="on"' : ""}>${esc(l)}</a>`).join("")}</nav>`
    : "";
  const tile = (v, l, note = "") => `<div class="t"><b>${v}</b><span>${l}</span>${note ? `<i>${note}</i>` : ""}</div>`;
  const tiles = [
    tile(pct(stats.svPct), "Save %"),
    tile(fix(stats.gaa), "GAA"),
    tile(signed(stats.gsax), "GSAx", "Goals saved above expected"),
    tile(pct(stats.xsv), "xSV%", "Expected save %"),
    tile(stats.hdSv == null ? "—" : pct(stats.hdSv), "High-danger SV%", stats.hdSv == null ? "" : `${stats.hdN} shots, 15%+ to score`),
    tile(`${stats.w}-${stats.l}-${stats.t}`, "Record"),
    tile(stats.so, "Shutouts"),
    tile(stats.gp, "Games"),
    tile(stats.sa, "Shots faced"),
  ].join("");
  const rows = settings.show_games ? games.slice().sort((a, b) => String(b.date || "").localeCompare(String(a.date || ""))).slice(0, 20)
    .map(g => {
      const sv = n(g.shots_against) ? (n(g.shots_against) - n(g.goals_against)) / n(g.shots_against) : null;
      return `<tr><td>${esc(g.date || "")}</td><td>${esc(g.opponent || "")}</td><td>${esc(g.result || "")}</td><td>${n(g.shots_against)}</td><td>${n(g.goals_against)}</td><td>${pct(sv)}</td></tr>`;
    }).join("") : "";
  const gamesTable = rows ? `<section><h2>Game log</h2><div class="scroll"><table><thead><tr><th>Date</th><th>Opponent</th><th>Result</th><th>SA</th><th>GA</th><th>SV%</th></tr></thead><tbody>${rows}</tbody></table></div></section>` : "";
  const contact = settings.contact_email && EMAIL_RE.test(settings.contact_email)
    ? `<a class="cta" href="mailto:${esc(settings.contact_email)}">Contact ${name}</a>` : "";
  const bio = settings.bio ? `<p class="bio">${esc(settings.bio)}</p>` : "";
  const mapNote = stats.covered
    ? `${map.count} shots faced, each tagged from game film.`
    : `${map.count} shots tagged from game film so far. Totals above come from the game sheets.`;
  return `<!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
<title>${name} | Goalie profile | NETRIX</title><meta name="robots" content="noindex,nofollow">
<meta property="og:title" content="${name}: goalie profile"><meta property="og:description" content="Save %, GSAx and every shot faced, from game film reviewed by NETRIX.">
<style>
*{box-sizing:border-box}body{margin:0;background:#0A1633;color:#fff;font-family:-apple-system,BlinkMacSystemFont,"Segoe UI",Helvetica,Arial,sans-serif;line-height:1.4}
.wrap{max-width:860px;margin:0 auto;padding:28px 20px 60px}
.top{display:flex;justify-content:space-between;align-items:center;font-size:12px;letter-spacing:.14em;text-transform:uppercase;color:rgba(255,255,255,.7)}
.top b{color:#fff;letter-spacing:.12em}
h1{font-size:clamp(38px,8vw,64px);line-height:1;margin:28px 0 10px;letter-spacing:-.03em}
.meta{color:rgba(255,255,255,.78);font-size:16px}.meta span+span:before{content:" · ";opacity:.6}
.ver{display:flex;gap:12px;align-items:flex-start;margin:22px 0 6px;padding:14px 16px;border-radius:14px;background:rgba(61,214,160,.1);border:1px solid rgba(61,214,160,.35)}
.ver strong{color:#3DD6A0}.ver p{margin:2px 0 0;font-size:14px;color:rgba(255,255,255,.8)}
.chips{display:flex;gap:8px;flex-wrap:wrap;margin:18px 0 0}.chips a{padding:7px 14px;border-radius:99px;border:1px solid rgba(255,255,255,.25);color:#fff;text-decoration:none;font-size:13px}.chips a.on{background:#fff;color:#0A1633;font-weight:600}
.grid{display:grid;grid-template-columns:repeat(3,1fr);gap:10px;margin:18px 0}
.t{padding:16px;border-radius:14px;background:rgba(255,255,255,.07);border:1px solid rgba(255,255,255,.12)}
.t b{display:block;font-size:30px;font-weight:600;letter-spacing:-.02em}.t span{display:block;font-size:12px;letter-spacing:.1em;text-transform:uppercase;color:rgba(255,255,255,.7);margin-top:2px}.t i{display:block;font-style:normal;font-size:12px;color:rgba(255,255,255,.55);margin-top:6px}
section{margin-top:30px}h2{font-size:13px;letter-spacing:.14em;text-transform:uppercase;color:rgba(255,255,255,.7);margin:0 0 12px;font-weight:600}
.map{max-width:430px;border-radius:14px;overflow:hidden}.map svg{display:block;width:100%}
.key{display:flex;gap:18px;font-size:13px;color:rgba(255,255,255,.8);margin-top:10px}.key i{display:inline-block;width:10px;height:10px;border-radius:50%;margin-right:6px}
.note{font-size:13px;color:rgba(255,255,255,.6);margin-top:8px}
.scroll{overflow-x:auto}table{border-collapse:collapse;width:100%;font-size:14px}th,td{text-align:left;padding:9px 10px;border-bottom:1px solid rgba(255,255,255,.12);white-space:nowrap}th{font-size:11px;letter-spacing:.1em;text-transform:uppercase;color:rgba(255,255,255,.6)}
.bio{font-size:16px;max-width:620px}.cta{display:inline-block;margin-top:20px;padding:13px 22px;border-radius:99px;background:#fff;color:#0A1633;font-weight:600;text-decoration:none}
.foot{margin-top:40px;font-size:12px;color:rgba(255,255,255,.55)}.foot a{color:#fff}.pr{background:none;border:1px solid rgba(255,255,255,.3);color:#fff;border-radius:99px;padding:6px 14px;font-size:12px;cursor:pointer}
@media(max-width:560px){.grid{grid-template-columns:repeat(2,1fr)}}
@media print{body{background:#fff;color:#000}.t,.ver{background:#fff;border-color:#bbb}.top,.t span,.t i,.meta,.ver p,.note,.key,th,h2,.foot{color:#333}.chips,.pr,.cta{display:none}.map{border:1px solid #bbb}}
</style></head><body><div class="wrap">
<div class="top"><b>NETRIX</b><button class="pr" onclick="window.print()">Save as PDF</button></div>
<h1>${name}</h1>
<div class="meta">${[...bits, ...phys].map(x => `<span>${x}</span>`).join("")}</div>
<div class="ver"><strong>&#10003; Verified</strong><div><p>Only games NETRIX reviewed from uploaded film are included, and every shot was tagged from that film.</p></div></div>
${chips}
<div class="grid">${tiles}</div>
<section><h2>Shot map</h2><div class="map">${map.svg}</div>
<div class="key"><span><i style="background:#3A55B8"></i>Save</span><span><i style="background:#FF6B7A"></i>Goal</span></div>
<p class="note">${esc(mapNote)}</p></section>
${gamesTable}
${bio ? `<section><h2>About</h2>${bio}</section>` : ""}
${contact}
<p class="foot">Stats verified by <a href="https://www.netrixapp.com/">NETRIX</a>. xSV% and GSAx use NETRIX's expected-goals model.</p>
</div></body></html>`;
}

function notFound(res) {
  res.status(404).setHeader("Content-Type", "text/html; charset=utf-8").setHeader("Cache-Control", "no-store");
  res.send(`<!doctype html><meta charset="utf-8"><meta name="robots" content="noindex"><title>Profile not available</title><body style="font-family:system-ui;background:#0A1633;color:#fff;display:grid;place-items:center;min-height:100vh;margin:0"><p>This profile isn't available.</p></body>`);
}

async function servePage(req, res) {
  const slug = String(req.query.slug || "").toLowerCase();
  if (!SLUG_RE.test(slug)) return notFound(res);
  const sp = await svc(`scout_profiles?select=*&slug=eq.${slug}&enabled=eq.true&limit=1`);
  const settings = sp[0];
  if (!settings) return notFound(res);
  const uid = settings.user_id;
  const [profiles, allGames] = await Promise.all([
    svc(`profiles?select=full_name,team,birth_year,level,league,catches,height_in,weight_lbs&id=eq.${uid}&limit=1`),
    verifiedGames(uid),
  ]);
  if (!profiles[0] || allGames.length < MIN_GAMES) return notFound(res);
  const bySeason = new Map();
  for (const g of allGames) {
    const k = seasonKey(g.season);
    if (k && !bySeason.has(k)) bySeason.set(k, String(g.season).trim().replace(/\s*season$/i, ""));
  }
  const seasons = [...bySeason].map(([key, label]) => ({ key, label }));
  const wanted = seasonKey(req.query.season);
  const activeSeason = bySeason.has(wanted) ? wanted : "";
  const games = activeSeason ? allGames.filter(g => seasonKey(g.season) === activeSeason) : allGames;
  const ids = games.map(g => g.id).filter(Number.isFinite);
  const shots = ids.length
    ? await svc(`Shots?select=outcome,xg,loc_x,loc_y&user_id=eq.${uid}&game_id=in.(${ids.join(",")})&limit=5000`)
    : [];
  const html = renderPage({ profile: profiles[0], settings, stats: computeStats(games, shots), seasons, activeSeason, games, shots });
  res.status(200).setHeader("Content-Type", "text/html; charset=utf-8");
  res.setHeader("Cache-Control", "public, max-age=0, s-maxage=60, stale-while-revalidate=300");
  res.send(html);
}

// ---------------- owner settings ----------------

const bearer = req => String(req.headers.authorization || "").replace(/^Bearer\s+/i, "");

async function handleOwner(req, res) {
  const token = bearer(req);
  const user = await verifyUser(token);
  if (!user) return res.status(401).json({ error: "Sign in again." });
  const body = typeof req.body === "string" ? JSON.parse(req.body || "{}") : (req.body || {});
  const [games, hasAccess, existing] = await Promise.all([
    verifiedGames(user.id).then(g => g.length),
    callerHasAccess(token).catch(() => false),
    svc(`scout_profiles?select=*&user_id=eq.${user.id}&limit=1`),
  ]);
  const eligible = games >= MIN_GAMES && !!hasAccess;
  const cur = existing[0] || null;
  const view = row => ({
    enabled: !!(row && row.enabled), slug: row ? row.slug : null,
    show_birth_year: !!(row && row.show_birth_year), show_physical: row ? row.show_physical !== false : true,
    show_games: row ? row.show_games !== false : true, bio: row ? row.bio || "" : "", contact_email: row ? row.contact_email || "" : "",
  });
  if (body.action === "get") {
    return res.status(200).json({ games, minGames: MIN_GAMES, hasAccess: !!hasAccess, eligible, settings: view(cur) });
  }
  if (body.action === "save") {
    const next = {
      enabled: !!body.enabled, show_birth_year: !!body.show_birth_year, show_physical: body.show_physical !== false,
      show_games: body.show_games !== false, bio: String(body.bio || "").trim().slice(0, 400) || null,
      contact_email: String(body.contact_email || "").trim().slice(0, 120) || null,
    };
    if (next.contact_email && !EMAIL_RE.test(next.contact_email)) return res.status(400).json({ error: "That email address doesn't look right." });
    if (next.enabled && !eligible) {
      return res.status(403).json({ error: games < MIN_GAMES ? `Your profile unlocks at ${MIN_GAMES} games. You have ${games}.` : "An active membership is required." });
    }
    let slug = cur && cur.slug;
    if (!slug) {
      const prof = await svc(`profiles?select=full_name&id=eq.${user.id}&limit=1`);
      slug = slugify(prof[0] && prof[0].full_name);
    }
    await svc("scout_profiles?on_conflict=user_id", {
      method: "POST", headers: { Prefer: "resolution=merge-duplicates,return=minimal" },
      body: JSON.stringify({ user_id: user.id, slug, ...next, updated_at: new Date().toISOString() }),
    });
    return res.status(200).json({ ok: true, games, minGames: MIN_GAMES, eligible, settings: view({ ...next, slug }) });
  }
  return res.status(400).json({ error: "Unknown action." });
}

export default async function handler(req, res) {
  try {
    if (req.method === "GET") return await servePage(req, res);
    if (req.method === "POST") return await handleOwner(req, res);
    res.setHeader("Allow", "GET, POST");
    return res.status(405).json({ error: "Method not allowed." });
  } catch (error) {
    return sendServerError(res, error);
  }
}
