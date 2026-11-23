# Audit, 22 Nov 2026: sampled moments where the drawn path and the detector shown a larger picture
# (960 px on its long side) disagree by more than 45 px of a 1080-wide picture, or where one of them
# has nothing. Those tiles go on a sheet to be judged by eye; the rest are counted as agreeing.
# Usage: python screen.py <sample out dir> <analysis dir> <weights.pt> <out.jpg>
import json, os, sys, collections
from PIL import Image, ImageDraw
from ultralytics import YOLO
out, analysis, weights, dest = sys.argv[1:5]
index = [r for r in json.load(open(os.path.join(out, 'index.json'))) if r.get('code') and r.get('frame') is not None]
model = YOLO(weights)
TILE, CROP, COLS = 300, 0.5, 6
trajs, tiles, counts, listed = {}, [], collections.Counter(), []
for r in index:
    f = os.path.join(out, 'frames', r['clip'], f"{r['frame']:05d}.jpg")
    if not os.path.exists(f): continue
    if r['clip'] not in trajs:
        trajs[r['clip']] = {p['frameIndex']: p for p in json.load(open(os.path.join(analysis, r['clip'] + '_trajectory.json')))['points']}
    im = Image.open(f); W, H = im.size; s = 1080 / W
    p = trajs[r['clip']].get(r['frame'])
    res = model.predict(f, imgsz=960, conf=0.2, iou=0.5, verbose=False, device='cpu')[0]
    head = None
    if res.keypoints is not None and len(res.boxes):
        k = res.keypoints.xy.cpu().numpy(); head = (float(k[0][2][0]), float(k[0][2][1])); conf = float(res.boxes.conf[0]); grip = (float(k[0][0][0]), float(k[0][0][1]))
    phase = r['code'][0]
    if p and head:
        d = ((p['x'] * W - head[0]) ** 2 + (p['y'] * H - head[1]) ** 2) ** 0.5 * s
        kind = 'agree' if d <= 45 else 'disagree'
    elif p: kind = 'path only'
    elif head: kind = 'detector only'
    else: kind = 'neither'
    counts[(phase, kind)] += 1
    if kind in ("agree", "neither") or (os.environ.get("CORE") and phase == "F" and kind == "path only"): continue
    tag = f"{r['n']}{r['code']}"
    c = (p['x'] * W, p['y'] * H) if p else head
    S = CROP * W; x0 = min(max(c[0] - S / 2, 0), W - S); y0 = min(max(c[1] - S / 2, 0), H - S); k_ = TILE / S
    t = im.crop((int(x0), int(y0), int(x0 + S), int(y0 + S))).resize((TILE, TILE), Image.LANCZOS); dr = ImageDraw.Draw(t)
    if p:
        x, y, rr = (c[0] - x0) * k_, (c[1] - y0) * k_, 0.016 * W * k_
        dr.ellipse((x - rr, y - rr, x + rr, y + rr), outline=(255, 230, 0), width=2)
    if head:
        hx, hy, gx, gy = (head[0] - x0) * k_, (head[1] - y0) * k_, (grip[0] - x0) * k_, (grip[1] - y0) * k_
        dr.line((gx, gy, hx, hy), fill=(0, 255, 255), width=1); dr.rectangle((hx - 5, hy - 5, hx + 5, hy + 5), outline=(0, 255, 255), width=1)
        dr.text((hx + 7, hy - 6), f"{conf:.2f}", fill=(0, 255, 255))
    label = f"{tag} {(r['source'] or '-')[:5]}"
    dr.rectangle((0, 0, 8 + 6 * len(label), 12), fill=(0, 0, 0)); dr.text((2, 0), label, fill=(255, 255, 255))
    tiles.append(t); listed.append((tag, kind))
per = COLS * 4
for sidx in range(0, len(tiles), per):
    chunk = tiles[sidx:sidx + per]
    sheet = Image.new('RGB', (COLS * TILE, ((len(chunk) + COLS - 1) // COLS) * TILE))
    for i, t in enumerate(chunk): sheet.paste(t, ((i % COLS) * TILE, (i // COLS) * TILE))
    sheet.save(dest.replace('.jpg', f'_{sidx // per + 1}.jpg'), quality=88)
phases = {'B': 'backswing', 'T': 'top', 'D': 'downswing', 'I': 'impact', 'F': 'after impact'}
for ph in 'BTDIF':
    n = sum(v for (a, b), v in counts.items() if a == ph)
    print(f"{phases[ph]:13} n {n:4} | " + ' | '.join(f"{k} {counts[(ph, k)]}" for k in ('agree', 'disagree', 'path only', 'detector only', 'neither')))
print('to judge:', ' '.join(f"{t}({k[0]})" for t, k in listed))
