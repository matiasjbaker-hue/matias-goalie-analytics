"""Net sides for films nobody marked: --run asks the cloud, then --label votes per period and
checks itself on the films a person marked.  Writes ml/data/net_auto.json (used by launch.load_films)."""
import argparse
import json
import sys
from pathlib import Path

import modal

sys.path.insert(0, str(Path(__file__).resolve().parent))
import shots_modal as S  # noqa: E402

DATA = S.REPO / "ml" / "data"


def films(path=DATA / "export_new" / "games.jsonl"):
    return {str(f["video_id"]): dict(f, video_id=str(f["video_id"])) for g in map(json.loads, open(path)) for f in g["film"]}


# Checked by eye on contact sheets, 2026-12-16 (camera behind the tracked net; 3105 only in periods 1-2).
GOALCAM = "3106 2721 4108 2706 4005 3461 4991 4948 4176 3613 4197 3105 3104".split()
NOT_NET = {"4200", "4201", "4203"}          # players' bench detected as a net: ignore big boxes
FIX = {"2010": "site mark is backwards (frames: P1 left, P2 right, P3 left)"}
LEFT = {p: "left" for p in ("1", "2", "3", "OT")}
MANUAL = {"4200": LEFT, "4201": LEFT, "4203": LEFT, "4198": {p: "right" for p in LEFT}}                       # read from contact sheets
PERIODS = ("1", "2", "3", "OT")


def period_at(pm, t):
    p = "1"
    for n in PERIODS[1:]:
        if isinstance(pm.get(n), (int, float)) and t >= pm[n]:
            p = n
    return p


def side_votes(film, rows, max_area=0.05):
    """[(t, vote)] per tagged shot: + net on the left, - on the right, weighted by confidence and distance from centre."""
    import stage2_modal as T
    by = {}
    for r in rows:
        b = T.pick_box([d for d in r["dets"] if (d[2] - d[0]) * (d[3] - d[1]) < max_area * T.DW * T.DH], 0, False)
        if b:
            x = (b[0] + b[2]) / 2 / T.DW - 0.5
            by.setdefault(r["t"], []).append(-(1 if x > 0 else -1) * b[4] * min(abs(x) * 4, 1))
    return [(t, sum(v) / len(v)) for t, v in sorted(by.items())]


def label():
    """Sides for films without a person's label -> ml/data/net_auto.json, weak periods filled by the usual end switches."""
    import collections
    sides = json.loads((Path(__file__).resolve().parent / "net_sides.json").read_text())
    out, weak, flips = {}, [], []
    for v, f in films().items():
        pm = f.get("period_marks") or {}
        if v in sides or (v not in FIX and (pm.get("_net") or pm.get("_sides"))):
            continue
        if v in GOALCAM or v in MANUAL:
            out[v] = MANUAL.get(v) or {"goalcam": True}
            continue
        rows = json.loads((DATA / "v2" / "net_at_shots" / f"{v}.json").read_text())
        votes = side_votes(f, rows)
        per = collections.defaultdict(list)
        for t, x in votes:
            per[period_at(pm, t)].append((t, x))
        strong = {}
        for p, xs in per.items():
            m = sum(x for _, x in xs) / len(xs)
            if abs(m) >= 0.05:
                strong[p] = 1 if m > 0 else -1
            # ends switched inside an unmarked period? best split of the votes into two opposite halves
            best = max((abs(sum(x for _, x in xs[:k])) + abs(sum(x for _, x in xs[k:])), k) for k in range(2, len(xs) - 1)) if len(xs) >= 5 else (0, 0)
            k = best[1]
            if k and sum(x for _, x in xs[:k]) * sum(x for _, x in xs[k:]) < 0 and best[0] - abs(sum(x for _, x in xs)) > 0.5:
                flips.append((v, p, [(round(t), round(x, 2)) for t, x in xs], k))
        parity = {"1": 1, "2": -1, "3": 1, "OT": -1}
        lab = {}
        for p in {period_at(pm, t) for t in f["shot_times"]} | set(strong):
            if p in strong:
                s_ = strong[p]
            elif strong:
                s_ = (1 if sum(strong[q] * parity[q] for q in strong) > 0 else -1) * parity[p]
                weak.append((v, p, "from other periods"))
            else:
                weak.append((v, p, "unknown"))
                continue
            lab[p] = "left" if s_ > 0 else "right"
        out[v] = lab or {"exclude": True}              # side not readable: left out of training
    return out, weak, flips


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--run", action="store_true")
    ap.add_argument("--label", action="store_true")
    a = ap.parse_args()
    fs = films()
    if a.label:
        out, weak, flips = label()
        (DATA / "net_auto.json").write_text(json.dumps(out, indent=0))
        print(len(out), "films labelled; weak:", weak)
        for f in flips:
            print("possible end switch without a mark:", f)
    if a.run:
        jobs = [dict(video_id=v, storage_path=f["storage_path"], shot_times=f["shot_times"]) for v, f in fs.items()]
        jobs.sort(key=lambda j: -len(j["shot_times"]))
        fn = modal.Function.from_name("goalieiq-train", "net_at_shots")
        calls = [fn.spawn(jobs[i::6]) for i in range(6)]
        print(len(jobs), "films,", sum(len(j["shot_times"]) for j in jobs), "shots")
        for c in calls:
            print(c.object_id, c.get())
