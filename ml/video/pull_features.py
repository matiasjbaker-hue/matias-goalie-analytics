"""Fetch the saved close-up and sound features for v2.py --eval, one file at a time with a time
limit and retries (a hung read otherwise stalls the whole comparison), checking that each opens.

    ml/.venv/bin/python ml/video/pull_features.py
"""
import subprocess
import sys
import time
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path

import numpy as np

sys.path.insert(0, str(Path(__file__).resolve().parent))
import launch as L  # noqa: E402
import v2  # noqa: E402

MODAL = str(Path(sys.executable).parent / "modal")


def good(p):
    try:
        with np.load(p) as z:
            return all(z[k] is not None for k in z.files)
    except Exception:
        return False


def fetch(name):
    p = v2.CACHE / name
    if good(p):
        return True
    p.parent.mkdir(parents=True, exist_ok=True)
    tmp = p.with_name(p.name + ".part")
    for _ in range(4):
        try:
            subprocess.run([MODAL, "volume", "get", "--force", "goalieiq-ml", f"stage2/{name}", str(tmp)],
                           capture_output=True, timeout=60)
        except subprocess.TimeoutExpired:
            pass
        if good(tmp):
            tmp.replace(p)
            return True
    tmp.unlink(missing_ok=True)
    return False


if __name__ == "__main__":
    t0, films = time.time(), L.load_films(True)
    cands = v2.candidates(films)
    want = [f"feats/{v}.npz" for v in cands] + [f"sound/{v}.npz" for v, f in cands.items() if f["new"]]
    with ThreadPoolExecutor(4) as pool:
        ok = list(pool.map(fetch, want))
    print(f"{sum(ok)} of {len(want)} files ready in {time.time() - t0:.0f} s; missing:", [w for w, k in zip(want, ok) if not k])
