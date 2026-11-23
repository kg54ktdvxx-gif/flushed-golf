# Audit, 22 Nov 2026: how often is the detector's most confident proposal on the club head, by the
# size of picture it is shown? Run on sample_path.py's frames, against the by-eye verdicts
# (judged17.json): where the path's ring was judged ON or at the EDGE of the head the path's point
# is taken as the head's place; where it was OFF and the head could be found, the place noted there.
# Distances are in pixels of a 1080-wide picture.
# Usage: python eval_sample.py <sample out dir> <analysis dir> <judged.json> <name=weights.pt@imgsz> ...
import json, os, sys, collections
from ultralytics import YOLO
out, analysis, judged = sys.argv[1:4]; configs = sys.argv[4:]
J = json.load(open(judged))
index = [r for r in json.load(open(os.path.join(out, 'index.json'))) if r.get('code') and r.get('frame') is not None]
verdict = {}
for k in ('EDGE', 'OFF', 'HIDDEN', 'NONE'):
    for t in J[k]: verdict[t] = k
trajs = {}
rows = []
for r in index:
    tag = f"{r['n']}{r['code']}"; v = verdict.get(tag, 'ON')
    if r['clip'] not in trajs:
        trajs[r['clip']] = {p['frameIndex']: p for p in json.load(open(os.path.join(analysis, r['clip'] + '_trajectory.json')))['points']}
    f = os.path.join(out, 'frames', r['clip'], f"{r['frame']:05d}.jpg")
    if not os.path.exists(f): continue
    rows.append((tag, v, r, f))
from PIL import Image
sizes = {}
def truth_of(tag, v, r, f):
    if f not in sizes: sizes[f] = Image.open(f).size
    W, H = sizes[f]
    if tag in J['truth']: return J['truth'][tag], W
    if v in ('ON', 'EDGE'):
        p = trajs[r['clip']].get(r['frame'])
        return ([p['x'] * W, p['y'] * H], W) if p else (None, W)
    return None, W
detail = {}
for cfg in configs:
    name, rest = cfg.split('=', 1); weights, imgsz = rest.rsplit('@', 1)
    model = YOLO(weights)
    tally = collections.defaultdict(collections.Counter); dists = collections.defaultdict(list)
    for tag, v, r, f in rows:
        t, W = truth_of(tag, v, r, f)
        if t is None: continue
        res = model.predict(f, imgsz=int(imgsz), conf=0.2, iou=0.5, verbose=False, device='cpu')[0]
        view = r['view']; scale = 1080 / W
        if res.keypoints is None or not len(res.boxes):
            tally[view]['nothing'] += 1; detail[(name, tag)] = None; continue
        k = res.keypoints.xy.cpu().numpy()
        best = None
        for i in range(len(res.boxes)):
            d = ((k[i][2][0] - t[0]) ** 2 + (k[i][2][1] - t[1]) ** 2) ** 0.5 * scale
            if i == 0: top = d
            best = d if best is None else min(best, d)
        tally[view]['top right' if top <= 45 else 'top wrong'] += 1
        tally[view]['any right'] += best <= 45
        if top <= 45: dists[view].append(top)
        detail[(name, tag)] = round(top)
    for view in sorted(tally):
        c = tally[view]; n = c['top right'] + c['top wrong'] + c['nothing']
        ds = sorted(dists[view]); med = ds[len(ds) // 2] if ds else float('nan')
        print(f"{name:14} {view:8} n {n:3} | most confident proposal on the head {100 * c['top right'] / n:5.1f}% | wrong place {100 * c['top wrong'] / n:4.1f}% | nothing {100 * c['nothing'] / n:4.1f}% | head among proposals {100 * c['any right'] / n:5.1f}% | median distance when right {med:.0f} px")
json.dump({f"{k[0]}|{k[1]}": v for k, v in detail.items()}, open(os.path.join(out, 'eval_detail.json'), 'w'))
