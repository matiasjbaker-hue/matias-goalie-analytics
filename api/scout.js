// ============================================================
// SCOUT PDF DATA
// ============================================================
//   POST /api/scout  { action:"get" }            unlock status + seasons
//   POST /api/scout  { action:"stats", season }  numbers for the PDF
// The numbers are computed here from reviewed games with the service
// key, so the PDF can't be edited by the goalie. The PDF itself is
// drawn in the browser.

import { SUPABASE_URL, verifyUser, callerHasAccess, sendServerError } from "./_lib/supabase.js";

export const MIN_GAMES = 5;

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

const n = v => (Number.isFinite(Number(v)) ? Number(v) : 0);
const seasonKey = s => String(s ?? "").toLowerCase().replace(/[^a-z0-9]/g, "");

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
  const isGoal = s => String(s.outcome || "").toLowerCase().startsWith("goal");
  const qs = games.filter(g => {
    const a = n(g.shots_against), b = n(g.goals_against);
    return a > 0 && ((a - b) / a >= 0.917 || (a < 20 && b <= 2));
  }).length;
  // Per-situation splits: only situations where he beats the expected-goals model, strongest first.
  const defs = [
    ["hd", "High-danger chances", s => n(s.xg) >= 0.15],
    ["screen", "Screened shots", s => s.screened === true],
    ["tip", "Tips and deflections", s => s.deflection === true],
    ["cross", "Cross-ice passes", s => s.cross_ice === true],
    ["reb", "Rebound chances", s => s.rebound === true],
  ];
  const splits = defs.map(([key, label, f]) => {
    const sub = shots.filter(f);
    const goals = sub.filter(isGoal).length;
    const exp = sub.reduce((a, s) => a + n(s.xg), 0);
    return { key, label, n: sub.length, sv: sub.length ? (sub.length - goals) / sub.length : null, gsax: exp - goals };
  }).filter(x => x.n >= 12 && x.gsax > 0.5).sort((a, b) => b.gsax - a.gsax).slice(0, 3);
  return {
    gp, sa, ga, w, l, t, so, tagged, covered, qs, splits,
    svPct: sa ? (sa - ga) / sa : null,
    gaa: mins ? (ga * 60) / mins : null,
    gsax: covered ? xg - goalsTagged : null,
    xsv: covered && tagged ? 1 - xg / tagged : null,
    hdN: hd.length,
    hdSv: hd.length >= 10 ? (hd.length - hdGoals) / hd.length : null,
  };
}

const bearer = req => String(req.headers.authorization || "").replace(/^Bearer\s+/i, "");

function seasonList(games) {
  const by = new Map();
  for (const g of games) {
    const k = seasonKey(g.season);
    if (k && !by.has(k)) by.set(k, String(g.season).trim().replace(/\s*season$/i, ""));
  }
  return [...by].map(([key, label]) => ({ key, label }));
}

async function handleOwner(req, res) {
  const token = bearer(req);
  const user = await verifyUser(token);
  if (!user) return res.status(401).json({ error: "Sign in again." });
  const body = typeof req.body === "string" ? JSON.parse(req.body || "{}") : (req.body || {});
  const [allGames, hasAccess] = await Promise.all([
    verifiedGames(user.id),
    callerHasAccess(token).catch(() => false),
  ]);
  const eligible = allGames.length >= MIN_GAMES && !!hasAccess;
  const seasons = seasonList(allGames);
  if (body.action === "get") {
    return res.status(200).json({ games: allGames.length, minGames: MIN_GAMES, hasAccess: !!hasAccess, eligible, seasons });
  }
  if (body.action === "stats") {
    if (!eligible) {
      return res.status(403).json({ error: allGames.length < MIN_GAMES ? `Your scout PDF unlocks at ${MIN_GAMES} reviewed games. You have ${allGames.length}.` : "An active membership is required." });
    }
    const wanted = seasonKey(body.season);
    const active = seasons.some(s => s.key === wanted) ? wanted : "";
    const games = active ? allGames.filter(g => seasonKey(g.season) === active) : allGames;
    const ids = games.map(g => g.id).filter(Number.isFinite);
    const [profiles, shots] = await Promise.all([
      svc(`profiles?select=full_name,team,birth_year,level,league,catches,height_in,weight_lbs&id=eq.${user.id}&limit=1`),
      ids.length ? svc(`Shots?select=outcome,xg,loc_x,loc_y,screened,deflection,cross_ice,rebound&user_id=eq.${user.id}&game_id=in.(${ids.join(",")})&limit=5000`) : [],
    ]);
    const label = active ? (seasons.find(s => s.key === active) || {}).label : "All reviewed games";
    return res.status(200).json({
      profile: profiles[0] || {},
      label,
      stats: computeStats(games, shots),
      shots: shots.filter(s => s.loc_x != null && s.loc_y != null)
        .map(s => [Number(s.loc_x), Number(s.loc_y), String(s.outcome || "").toLowerCase().startsWith("goal") ? 1 : 0]),
      best: games.filter(g => n(g.shots_against) >= 15)
        .map(g => ({ date: g.date || "", opp: g.opponent || "", res: g.result || "", sa: n(g.shots_against), ga: n(g.goals_against) }))
        .sort((a, b) => ((b.sa - b.ga) / b.sa - (a.sa - a.ga) / a.sa) || (b.sa - a.sa)).slice(0, 5),
    });
  }
  return res.status(400).json({ error: "Unknown action." });
}

export default async function handler(req, res) {
  try {
    if (req.method === "POST") return await handleOwner(req, res);
    res.setHeader("Allow", "POST");
    return res.status(405).json({ error: "Method not allowed." });
  } catch (error) {
    return sendServerError(res, error);
  }
}
