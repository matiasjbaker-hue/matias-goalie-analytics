"""Is v2 really better than the live model, and does averaging the two help? (local, free)
Extras/h at 70% / 80% of tagged shots found, new games, with a bootstrap over goalies.

    ml/.venv/bin/python ml/video/v2_blend.py
"""
import sys
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import launch as L  # noqa: E402
import v2  # noqa: E402

films = L.load_films(True)
cands = v2.candidates(films)
R = v2.rows_of(films, cands)
F, _ = v2.stack_inputs(R)
new_s = v2.cv(F, R["y"], R["fold"], 1.0)
vid, y = np.array(R["v"]), np.asarray(R["y"])
is_new = np.array([cands[v]["new"] for v in vid])
live = v2.lgt(np.where(np.isnan(R["live"]), 0.5, R["live"]))
known = {films[v]["user_id"] for v in v2.old_cands() if v in films}
score = {"live": live, "v2": new_s, "average": (live + new_s) / 2}


def extras(s, rows, n, h, rec):
    o = rows[np.argsort(-s[rows])]
    tp = np.cumsum(y[o])
    k = int(np.searchsorted(tp, rec * n))
    return (k + 1 - tp[k]) / h if k < len(tp) else np.nan


rng = np.random.default_rng(0)
for title, pick in (("goalies never seen", lambda v: films[v]["user_id"] not in known), ("all new games", lambda v: True)):
    by = {}
    for v in cands:
        if cands[v]["new"] and pick(v):
            by.setdefault(films[v]["user_id"], []).append(v)
    rows_of_film = {v: np.flatnonzero(vid == v) for vs in by.values() for v in vs}
    def stats(goalies):
        vs = [v for g in goalies for v in by[g]]
        rows = np.concatenate([rows_of_film[v] for v in vs])
        n, h = sum(cands[v]["n_true"] for v in vs), sum(cands[v]["hours"] for v in vs)
        return {(k, r): extras(s, rows, n, h, r) for k, s in score.items() for r in (0.7, 0.8)}
    gs = list(by); base = stats(gs)
    boot = [stats([gs[i] for i in rng.integers(0, len(gs), len(gs))]) for _ in range(500)]
    print(f"\n{title}: {len(gs)} goalies")
    for r in (0.7, 0.8):
        for k in ("live", "v2", "average"):
            d = np.array([b[k, r] / b["live", r] - 1 for b in boot])
            lo, hi = np.nanpercentile(d, [2.5, 97.5])
            print(f"  @{r:.0%} {k:8s} {base[k, r]:5.1f} extras/h  vs live {base[k, r] / base['live', r] - 1:+.0%} (95% range {lo:+.0%} to {hi:+.0%})")
