# Audit tools: would showing the detector only the part of the picture the golfer and club can be in
# find more heads than showing it the whole picture? On the 17 Nov clips the golfer is 17% of the
# picture's height, and in the 360 x 640 picture the detector is given the club head is 3 or 4 px.
#
# For each sampled frame with a known head position (sample_path.py, judged17.json): the shipped
# Core ML model on the whole picture as the app prepares it (640 on the long side, black square),
# and on a square cut round the golfer, `REACH` golfer heights on a side (never wider than the
# picture), shrunk or enlarged to 640. Counted right within 45 px of the head (1080-wide picture).
#
# Usage: python diag_crop.py <sample out dir> <analysis dir> <judged.json> <shipped.mlpackage> [reach, default 3.3]
import collections, json, os, sys
import numpy as np
from PIL import Image
import coremltools as ct
out, analysis, judged, shipped = sys.argv[1:5]
REACH = float(sys.argv[5]) if len(sys.argv) > 5 else 3.3
J = json.load(open(judged)); verdict = {}
for k in ('EDGE', 'OFF', 'HIDDEN', 'NONE'):
    for t in J[k]: verdict[t] = k
index = [r for r in json.load(open(os.path.join(out, 'index.json'))) if r.get('code') and r.get('frame') is not None]
model = ct.models.MLModel(shipped); name = model.get_spec().description.input[0].name
cache = {}

def clip(c):
    if c not in cache:
        d = json.load(open(os.path.join(analysis, c + '.json')))
        t = {p['frameIndex']: p for p in json.load(open(os.path.join(analysis, c + '_trajectory.json')))['points']}
        # the golfer: height from nose to ankles and where the hips are, median over the measured poses
        hs, cx, cy = [], [], []
        for f in d['frames'].values():
            p = f.get('pose')
            if not p: continue
            k = p['keypoints']
            if len(k) < 17 or min(k[i]['confidence'] for i in (0, 11, 12, 15, 16)) < 0.3: continue
            hs.append((k[15]['position'][1] + k[16]['position'][1]) / 2 - k[0]['position'][1])
            cx.append((k[11]['position'][0] + k[12]['position'][0]) / 2); cy.append((k[11]['position'][1] + k[12]['position'][1]) / 2)
        cache[c] = (d, t, (np.median(hs) * 1.12, np.median(cx), np.median(cy)) if hs else None)
    return cache[c]

def top(sq):
    a = next(v for v in model.predict({name: sq}).values() if hasattr(v, 'shape') and len(v.shape) == 3)[0]
    i = int(np.argmax(a[4]))
    return None if a[4, i] < 0.20 or a[13, i] <= 0.15 else (float(a[4, i]), float(a[11, i]), float(a[12, i]))

tally = collections.defaultdict(collections.Counter); heights = []; changed = []
for r in index:
    tag = f"{r['n']}{r['code']}"; v = verdict.get(tag, 'ON')
    f = os.path.join(out, 'frames', r['clip'], f"{r['frame']:05d}.jpg")
    if not os.path.exists(f): continue
    d, traj, golfer = clip(r['clip'])
    im = Image.open(f).convert('RGB'); W, H = im.size
    if tag in J['truth']: t = J['truth'][tag]
    elif v in ('ON', 'EDGE') and r['frame'] in traj: t = [traj[r['frame']]['x'] * W, traj[r['frame']]['y'] * H]
    else: continue
    k = 1080 / W; res = {}
    s = 640 / max(W, H); small = im.resize((round(W * s), round(H * s)), Image.LANCZOS)
    sq = Image.new('RGB', (640, 640)); ox, oy = (640 - small.width) // 2, (640 - small.height) // 2; sq.paste(small, (ox, oy))
    a = top(sq); res['whole picture'] = None if a is None else ((a[1] - ox) / s, (a[2] - oy) / s)
    if golfer:
        gh, gx, gy = golfer; heights.append(gh)
        side = min(REACH * gh * H, W, H)
        x0 = min(max(gx * W - side / 2, 0), W - side); y0 = min(max(gy * H - side / 2, 0), H - side)
        cut = im.crop((int(x0), int(y0), int(x0 + side), int(y0 + side))).resize((640, 640), Image.LANCZOS)
        a = top(cut); res['round the golfer'] = None if a is None else (x0 + a[1] * side / 640, y0 + a[2] * side / 640)
        inside = x0 <= t[0] <= x0 + side and y0 <= t[1] <= y0 + side
        if not inside: tally[(r['view'], 'head outside the cut')]['n'] += 1
    kinds = {}
    for name_, p in res.items():
        kind = 'nothing' if p is None else ('right' if ((p[0] - t[0]) ** 2 + (p[1] - t[1]) ** 2) ** 0.5 * k <= 45 else 'wrong')
        tally[(r['view'], name_)][kind] += 1; kinds[name_] = kind
    if len(kinds) == 2 and kinds['whole picture'] != kinds['round the golfer']: changed.append(f"{tag}:{kinds['whole picture']}>{kinds['round the golfer']}")
print(f"golfer's height, share of the picture: median {np.median(heights):.2f}; the cut is {REACH} of those on a side")
for key in sorted(tally):
    c = tally[key]
    if 'n' in c: print(f"{key[0]:8} {key[1]}: {c['n']}"); continue
    n = sum(c.values())
    print(f"{key[0]:8} {key[1]:17} n {n:3} | on the head {100 * c['right'] / n:5.1f}% | wrong {100 * c['wrong'] / n:4.1f}% | nothing {100 * c['nothing'] / n:4.1f}%")
print('changed:', ' '.join(changed))
