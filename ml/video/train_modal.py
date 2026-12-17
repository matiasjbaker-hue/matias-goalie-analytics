"""
Training-side jobs for new games, kept out of the two live apps (goalieiq-shots and
goalieiq-stage2), so nothing here can change what the site runs.

    ml/.venv/bin/modal deploy ml/video/train_modal.py

  net_at_shots   which side the tracked net is on: OWLv2 on frames at tagged shots, where the
                 camera is on the tracked goalie's net (ml/video/net_auto.py turns it into labels)
  scan           the live first model's moments on prepared films (it never trained on them)
  harvest        the live second opinion on those moments, keeping close-ups and features
  finetune       the close-up model on every film's moments, with checkpoints
"""
import json
import sys
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import modal

sys.path.insert(0, str(Path(__file__).resolve().parent))
import shots_modal as S  # noqa: E402
import stage2_modal as T  # noqa: E402

app = modal.App("goalieiq-train")
image = T.image.add_local_python_source("stage2_modal")
volume = modal.Volume.from_name("goalieiq-ml", create_if_missing=True)
secret = modal.Secret.from_name("goalieiq-r2")


@app.function(image=image, gpu="A10G", volumes={"/data": volume}, secrets=[secret], cpu=8.0, memory=16384,
              timeout=2 * 3600, retries=1)
def net_at_shots(films, looks=(0.0, 1.0)):
    """films: [{video_id, storage_path, shot_times}] -> /data/stage2/net_at_shots/<id>.json:
    [{t, look, dets: [[x0, y0, x1, y1, score, query], ...]}] in 640x360 coordinates."""
    import torch
    from PIL import Image
    from transformers import Owlv2Processor, Owlv2ForObjectDetection
    volume.reload()
    out_dir = T.SUB / "net_at_shots"
    out_dir.mkdir(parents=True, exist_ok=True)
    proc = Owlv2Processor.from_pretrained(T.OWL)
    model = Owlv2ForObjectDetection.from_pretrained(T.OWL).cuda().eval()
    post = getattr(proc, "post_process_grounded_object_detection", None) or proc.post_process_object_detection
    for film in films:
        path = out_dir / f"{film['video_id']}.json"
        if path.exists():
            continue
        url = S.r2_url(film["storage_path"])
        want = [(t, dt) for t in film["shot_times"] for dt in looks]
        with ThreadPoolExecutor(16) as pool:
            frames = list(pool.map(lambda w: T.orig_frame(url, w[0] + w[1]), want))
        queue = [(w, Image.fromarray(im)) for w, im in zip(want, frames) if im is not None]
        rows = []
        for b in range(0, len(queue), 16):
            chunk = queue[b: b + 16]
            inputs = proc(text=[T.QUERIES] * len(chunk), images=[c[1] for c in chunk], return_tensors="pt").to("cuda")
            with torch.no_grad(), torch.autocast("cuda", dtype=torch.float16):
                o = model(**inputs)
            o.logits, o.pred_boxes = o.logits.float(), o.pred_boxes.float()
            sz = torch.tensor([[T.DW, T.DW]] * len(chunk), device="cuda")
            res = post(outputs=o, threshold=0.08, target_sizes=sz)
            for (w, _), r in zip(chunk, res):
                rows.append(dict(t=w[0], look=w[1], dets=[[*[round(float(x), 1) for x in bb], round(float(s), 3), int(q)]
                                 for bb, s, q in zip(r["boxes"].cpu(), r["scores"].cpu(), r["labels"].cpu())]))
        path.write_text(json.dumps(rows))
        volume.commit()
        print(f"{film['video_id']}: {len(rows)}/{len(want)} frames", flush=True)
    return len(films)


@app.function(image=image, gpu="A10G", volumes={"/data": volume}, cpu=4.0, memory=32768, timeout=4 * 3600, retries=1)
def scan(films):
    """Round-4 final.pt (the live model, trained on the first 98 films) on films prepared by
    S.prepare_film -> /data/stage2/scan/<id>.json {segments: [[t0, t1]], shots: [{t, score}]}."""
    volume.reload()
    out_dir = T.SUB / "scan"
    out_dir.mkdir(parents=True, exist_ok=True)
    model, name = S.load_trained("cuda")
    for film in films:
        path = out_dir / f"{film['video_id']}.json"
        if path.exists() or not (S.DATA / "windows" / f"{film['video_id']}.json").exists():
            continue
        shots, spans = [], []
        for times, scores, a, b in S.score_core(model, S.DATA, film, device="cuda", canonical=True):
            if len(times) < 3:
                continue
            spans.append([float(times[0]), float(times[-1])])
            pt, ps = S.pick_peaks(times, scores, S.SUGGEST_THRESHOLD)
            shots += [{"t": round(float(t), 2), "score": round(float(s), 3)} for t, s in zip(pt, ps)]
        path.write_text(json.dumps(dict(video_id=film["video_id"], model=name, spans=spans, shots=sorted(shots, key=lambda s: s["t"]))))
        volume.commit()
        print(f"{film['video_id']}: {len(shots)} moments", flush=True)
    return len(films)


def local_copy(storage_path, dest):
    """Download the whole film first. Some films take 10-60 s per seek over the network (hours per
    game, with the GPU idle); from local disk every film reads at full speed."""
    import shutil
    import urllib.request
    for attempt in range(3):
        try:
            with urllib.request.urlopen(S.r2_url(storage_path), timeout=120) as r, open(dest, "wb") as f:
                shutil.copyfileobj(r, f, 16 << 20)
                want = int(r.headers.get("Content-Length") or 0)
            if not want or dest.stat().st_size == want:
                return dest
        except OSError as e:
            print(f"download attempt {attempt + 1}: {type(e).__name__}", flush=True)
    raise RuntimeError("download failed")


@app.function(image=image, gpu="A10G", volumes={"/data": volume}, secrets=[secret], cpu=8.0, memory=16384,
              timeout=3600, retries=1, max_containers=6)
def harvest(film):
    """The live second opinion on one film's moments (an honest score: it never saw these games),
    saving close-ups + features -> /data/stage2/live/<id>.json {shots: [{t, score, s2}], summary}.
    One film per call, so a slow or bad film can't take others down with it."""
    import time
    volume.reload()
    v = str(film["video_id"])
    path, found = T.SUB / "live" / f"{v}.json", T.SUB / "scan" / f"{v}.json"
    path.parent.mkdir(parents=True, exist_ok=True)
    if path.exists() or not found.exists():
        return v, "skipped"
    t0, tmp = time.time(), Path(f"/tmp/film_{v}{Path(film['storage_path']).suffix}")
    real = S.r2_url
    try:
        local_copy(film["storage_path"], tmp)
        print(f"{v}: downloaded {tmp.stat().st_size / 1e9:.1f} GB in {time.time() - t0:.0f} s", flush=True)
        S.r2_url = lambda _: str(tmp)                  # rescore reads the local copy
        res = T.rescore.local(film, json.loads(found.read_text())["shots"], True)
    finally:
        S.r2_url = real
        tmp.unlink(missing_ok=True)
    path.write_text(json.dumps(res))
    volume.commit()
    return v, "done"


@app.function(image=image, volumes={"/data": volume}, cpu=0.25, timeout=6 * 3600)
def harvest_all(films):
    """Cloud-side glue, so the laptop can sleep."""
    return [r if isinstance(r, tuple) else repr(r) for r in harvest.map(films, return_exceptions=True)]


@app.function(image=image, gpu="A10G", volumes={"/data": volume}, cpu=8.0, memory=32768, timeout=12 * 3600, retries=2)
def finetune(fold, jobs, labels, folds, epochs=8, batch=16, variant="v2"):
    return T.finetune.local(fold, jobs, labels, folds, epochs, batch, variant)
