"""
Version 2 of the second opinion (2026-12-16): same recipe, 2.7x the games.

The first model (round 4, live) stays the moment finder. It never trained on the games tagged
since 2026-11-17, so its moments on them, and the live second opinion's scores, are honest tests.

    ml/.venv/bin/python ml/video/v2.py --scan       # live first model on the new films
    ml/.venv/bin/python ml/video/v2.py --harvest    # live second opinion on them + training data
    ml/.venv/bin/python ml/video/v2.py --live       # how the live model does on games it never saw
    ml/.venv/bin/python ml/video/v2.py --finetune   # 3 goalie folds (then --final)
    ml/.venv/bin/python ml/video/v2.py --eval       # new vs live on the same games, goalies held out
    ml/.venv/bin/python ml/video/v2.py --export     # only if better: stack_v2.json
"""
import argparse
import io
import json
import sys
import time
from pathlib import Path

import modal
import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import shots_modal as S  # noqa: E402
import launch as L  # noqa: E402
import audio_eval as AE  # noqa: E402

DATA = S.REPO / "ml" / "data"
CACHE = DATA / "v2"
VOL = modal.Volume.from_name("goalieiq-ml")
FOLDS = 3
fn = lambda name: modal.Function.from_name("goalieiq-train", name)


def pull(remote, local):
    """Download once, then use the local copy."""
    p = CACHE / local
    if not p.exists():
        p.parent.mkdir(parents=True, exist_ok=True)
        data = b"".join(VOL.read_file(remote))
        p.write_bytes(data)
    return p


def names(folder):
    try:
        return {e.path.split("/")[-1].rsplit(".", 1)[0] for e in VOL.listdir(folder)}
    except Exception:
        return set()


def old_cands():
    return json.loads((DATA / "audio" / "candidates.json").read_text())


def new_films(films):
    old = old_cands()
    return {v: f for v, f in films.items() if v not in old and not (f.get("net_sides") or {}).get("exclude")}


def candidates(films):
    """{video: {cands: [{t, score, shot}], n_true, hours, goalcam, new}} for every film with moments."""
    out = {}
    for v, f in old_cands().items():
        if v in films and f["cands"]:
            out[v] = dict(cands=f["cands"], n_true=f["n_true"], hours=f["hours"], new=False,
                          goalcam=bool((films[v].get("net_sides") or {}).get("goalcam")))
    have = names("stage2/live")
    for v, f in new_films(films).items():
        if v not in have:
            continue
        live = json.loads(pull(f"stage2/live/{v}.json", f"live/{v}.json").read_text())
        spans = json.loads(pull(f"stage2/scan/{v}.json", f"scan/{v}.json").read_text())["spans"]
        cands, n_true, hours = [], 0, 0.0
        for a, b in spans:
            true = sorted(x for x in f["shot_times"] if a - 1 <= x <= b + 1)
            seg = [s for s in live["shots"] if a <= s["t"] <= b]
            _, _, mp, _ = S.match([s["t"] for s in seg], true)
            cands += [dict(t=s["t"], score=s["score"], s2=s["s2"], i=live["shots"].index(s), shot=int(k in mp)) for k, s in enumerate(seg)]
            n_true += len(true)
            hours += (b - a + S.STRIDE) / 3600
        if cands:
            assert [c["i"] for c in cands] == list(range(len(live["shots"]))), v    # clip number = list position
            out[v] = dict(cands=cands, n_true=n_true, hours=hours, new=True, goalcam=bool(live["summary"].get("goalcam")))
    return out


def jobs_of(films, cands):
    return [dict(video_id=v, storage_path=films[v]["storage_path"], cands=[c["t"] for c in f["cands"]],
                 sides=[S.tracked_side(films[v], c["t"]) for c in f["cands"]], goalcam=f["goalcam"]) for v, f in cands.items()]


lgt = lambda p: np.log(np.clip(p, 1e-6, 1 - 1e-6) / np.clip(1 - np.asarray(p, float), 1e-6, 1))


def rows_of(films, cands, oof_dir="oof_v2", folds=range(FOLDS)):
    """One row per moment: y, goalie fold, round-4 score, close-up score (out of fold), frozen + sound features."""
    fold_of, _ = S.goalie_folds(films, FOLDS)
    oof = {}
    for k in folds:
        oof.update(json.loads(pull(f"stage2/{oof_dir}/fold{k}.json", f"{oof_dir}/fold{k}.json").read_text()))
    R = dict(v=[], y=[], fold=[], s=[], live=[], ft=[], x=[], a=[])
    for v, f in cands.items():
        n = len(f["cands"])
        z = np.load(pull(f"stage2/feats/{v}.npz", f"feats/{v}.npz"))
        snd = None
        if f["new"]:
            q = np.load(pull(f"stage2/sound/{v}.npz", f"sound/{v}.npz"))
            if bool(q["has_audio"]) and len(q["x"]) == n:
                snd = q["x"].astype(np.float32)
        elif (AE.EMB / f"{v}.npz").exists():
            q = np.load(AE.EMB / f"{v}.npz")
            if bool(q["has_audio"]) and len(q["emb_at"]) == n:
                r = float(q["film_rms"])
                snd = np.c_[q["emb_at"], q["emb_after"], np.log(q["rms_at"] / r), np.log(q["rms_after"] / r)].astype(np.float32)
        assert len(z["at"]) == n, v
        for i, c in enumerate(f["cands"]):
            p = (oof.get(v) or [None] * n)[i]
            R["v"].append(v); R["y"].append(c["shot"]); R["fold"].append(fold_of[v]); R["s"].append(c["score"])
            R["live"].append(c.get("s2", np.nan)); R["ft"].append(np.nan if p is None else p)
            R["x"].append(np.concatenate([z["at"][i], z["after"][i]]).astype(np.float32))
            R["a"].append(None if snd is None else snd[i])
    for k in ("v", "y", "fold", "s", "live", "ft"):
        R[k] = np.array(R[k])
    R["x"] = np.stack(R["x"])
    R["has_a"] = np.array([a is not None for a in R["a"]])
    return R


def model(C):
    from sklearn.linear_model import LogisticRegression
    from sklearn.pipeline import make_pipeline
    from sklearn.preprocessing import StandardScaler
    return make_pipeline(StandardScaler(), LogisticRegression(C=C, max_iter=4000, class_weight="balanced"))


def cv(F, y, fold, C):
    out = np.zeros(len(y))
    for k in sorted(set(fold)):
        te = fold == k
        out[te] = model(C).fit(F[~te], y[~te]).decision_function(F[te])
    return out


def stack_inputs(R):
    """The five numbers the stack sees, every one out of fold."""
    frozen = cv(R["x"], R["y"], R["fold"], 0.001)
    snd, h = np.zeros(len(R["y"])), R["has_a"]
    A = np.stack([R["a"][i] for i in np.where(h)[0]])
    snd[h] = cv(A, R["y"][h], R["fold"][h], 0.001)
    ft = lgt(np.where(np.isnan(R["ft"]), 0.5, R["ft"]))
    return np.c_[lgt(R["s"]), frozen, ft, snd, h.astype(float)], A


def table(cands, R, scorers, mask, title):
    from sklearn.metrics import roc_auc_score
    used = sorted(set(R["v"][mask]))
    n_true, hours = sum(cands[v]["n_true"] for v in used), sum(cands[v]["hours"] for v in used)
    y = R["y"][mask]
    lines = [f"## {title}", "", f"{len(used)} film files, {hours:.0f} h, {n_true} tagged shots ({int(y.sum())} among the {len(y)} moments). "
             "Extras per hour of film at the share of tagged shots found (share of kept moments that are real).", "",
             "| scorer | AUC | @80% | @70% | @60% | @50% |", "|---|---|---|---|---|---|"]
    for name, s in scorers:
        c = AE.curve(s[mask], y, n_true, hours)
        cell = lambda r: "—" if c[r] is None else f"{c[r][0]:.0f} ({c[r][1] * 100:.0f}%)"
        lines.append(f"| {name} | {roc_auc_score(y, s[mask]):.3f} | " + " | ".join(cell(r) for r in (0.8, 0.7, 0.6, 0.5)) + " |")
    return lines + [""]


def live_report(films, cands):
    """The live setting itself (0.534 = Fewer extras, 0.259 = Catch more) on games it never saw."""
    old_goalies = {films[v]["user_id"] for v in old_cands() if v in films}
    print(f"{sum(f['new'] for f in cands.values())} new films")
    for name, pick in (("all new games", lambda v: True), ("goalies never seen", lambda v: films[v]["user_id"] not in old_goalies),
                       ("goalies it knows", lambda v: films[v]["user_id"] in old_goalies)):
        use = [v for v, f in cands.items() if f["new"] and pick(v)]
        n, h = sum(cands[v]["n_true"] for v in use), sum(cands[v]["hours"] for v in use)
        for lab, key, th in (("live, Fewer extras", "s2", 0.534), ("live, Catch more", "s2", 0.259), ("first model alone >=0.2", "score", 0.2), ("every moment", "score", 0)):
            keep = [c for v in use for c in cands[v]["cands"] if c[key] >= th]
            tp = sum(c["shot"] for c in keep)
            print(f"{name:20s} {len(use):4d} films {h:5.0f} h | {lab:24s} found {tp / n:5.1%} of {n}, {(len(keep) - tp) / h:5.1f} extras/h, {tp / max(len(keep), 1):.0%} real")


def main():
    ap = argparse.ArgumentParser()
    for a in ("scan", "harvest", "status", "live", "finetune", "final", "eval", "export", "upload"):
        ap.add_argument(f"--{a}", action="store_true")
    a = ap.parse_args()
    films = L.load_films(True)
    new = new_films(films)
    slim = lambda f: {k: f.get(k) for k in ("video_id", "storage_path", "duration_seconds", "period_marks", "net_sides")}
    if a.scan or a.harvest:
        todo = [slim(f) for v, f in new.items() if v not in names("stage2/scan" if a.scan else "stage2/live")]
        todo.sort(key=lambda f: -(f["duration_seconds"] or 0))
        if a.scan:
            n = min(4, max(len(todo), 1))
            for i in range(n):
                print(fn("scan").spawn(todo[i::n]).object_id)
        else:
            print(fn("harvest_all").spawn(todo).object_id)
        print(len(todo), "films started")
        return
    if a.status:
        for d in ("windows", "stage2/scan", "stage2/live", "stage2/oof_v2", "stage2/ckpt"):
            print(d, len(names(d) & set(new)) if d in ("windows", "stage2/scan", "stage2/live") else sorted(names(d)), "of", len(new))
        return
    cands = candidates(films)
    if a.live:
        live_report(films, cands)
    if a.finetune or a.final:
        jobs = jobs_of(films, cands)
        labels = {v: [c["shot"] for c in f["cands"]] for v, f in cands.items()}
        folds, _ = S.goalie_folds(films, FOLDS)
        print(len(jobs), "films", sum(map(len, labels.values())), "moments", sum(map(sum, labels.values())), "shots")
        for k in ([-1] if a.final else range(FOLDS)):
            print(f"fold {k}:", fn("finetune").spawn(k, jobs, labels, folds).object_id)
    if a.eval or a.export:
        R = rows_of(films, cands)
        F, A = stack_inputs(R)
        s = cv(F, R["y"], R["fold"], 1.0)
        is_new = np.array([cands[v]["new"] for v in R["v"]])
        known = {films[v]["user_id"] for v in old_cands() if v in films}
        unseen = np.array([films[v]["user_id"] not in known for v in R["v"]])
        live = np.where(np.isnan(R["live"]), 0, R["live"])
        sc = [("first model alone", F[:, 0]), ("**live model**", live), ("new close-up model alone", F[:, 2]), ("**new version**", s)]
        lines = ["# Second opinion v2: same recipe, more games", ""]
        lines += table(cands, R, sc, is_new & unseen, "New games of goalies neither version has trained on")
        lines += table(cands, R, sc, is_new, "All games tagged since 2026-11-17")
        lines += table(cands, R, [sc[0], sc[2], sc[3]], np.ones(len(s), bool), "Every game (new version only)")
        CACHE.mkdir(exist_ok=True)
        (CACHE / "report.md").write_text("\n".join(lines)); print("\n".join(lines))
    if a.export:
        dump = lambda m: dict(mean=m[0].mean_.tolist(), scale=m[0].scale_.tolist(), coef=m[1].coef_[0].tolist(), intercept=float(m[1].intercept_[0]))
        y, n_true, hours = R["y"], sum(f["n_true"] for f in cands.values()), sum(f["hours"] for f in cands.values())
        prob = 1 / (1 + np.exp(-s)); o = np.argsort(-prob); tp, fp = np.cumsum(y[o]), np.cumsum(1 - y[o])
        th, pts = {}, {}
        for name, rec in (("fewer", 0.70), ("more", 0.80)):
            k = int(np.searchsorted(tp, rec * n_true))
            th[name] = round(float(prob[o][k]), 4)
            pts[name] = dict(found=round(float(tp[k] / n_true), 3), extras_per_hour=round(float(fp[k] / hours), 1), precision=round(float(tp[k] / (tp[k] + fp[k])), 3))
        # Averaged with the live model (what ships): thresholds on the mean of the two logits, over the games both scored
        lg = lgt(np.where(np.isnan(R["live"]), 0.5, R["live"])); ok = ~np.isnan(R["live"]) & is_new          # new games only: the live model never trained on them (its scores on old games are too good)
        av = (lg + s) / 2; pa = 1 / (1 + np.exp(-av))
        vids = set(np.array(R["v"])[ok]); n_a, h_a = sum(cands[v]["n_true"] for v in vids), sum(cands[v]["hours"] for v in vids)   # every tagged shot, including ones no moment covers
        oa = np.argsort(-np.where(ok, pa, -1)); tpa, fpa = np.cumsum(y[oa] * ok[oa]), np.cumsum((1 - y[oa]) * ok[oa])
        th_avg, pts_avg = {}, {}
        for name, rec in (("fewer", 0.70), ("more", 0.80)):
            k = int(np.searchsorted(tpa, rec * n_a))
            th_avg[name] = round(float(pa[oa][k]), 4)
            pts_avg[name] = dict(found=round(float(tpa[k] / n_a), 3), extras_per_hour=round(float(fpa[k] / h_a), 1), precision=round(float(tpa[k] / (tpa[k] + fpa[k])), 3))
        out = dict(version=2, made=time.strftime("%Y-%m-%d"), closeup="final_closeup_v2.pt", thresholds_avg=th_avg, cv_avg=pts_avg,
                   features=["round4_logit", "frozen", "closeup_logit", "sound", "has_sound"],
                   frozen=dump(model(0.001).fit(R["x"], y)), sound=dump(model(0.001).fit(A, y[R["has_a"]])), stack=dump(model(1.0).fit(F, y)),
                   thresholds=th, cv=pts, trained_on=dict(films=len(cands), moments=len(y), shots=int(y.sum())))
        (CACHE / "stack_v2.json").write_text(json.dumps(out))
        if a.upload:                                   # off by default: the live service picks this file up as soon as it exists
            with VOL.batch_upload(force=True) as b:
                b.put_file(str(CACHE / "stack_v2.json"), "/stage2/stack_v2.json")
            print("uploaded stack_v2.json")
        print(json.dumps(dict(thresholds=th, cv=pts, thresholds_avg=th_avg, cv_avg=pts_avg), indent=1))


if __name__ == "__main__":
    main()
