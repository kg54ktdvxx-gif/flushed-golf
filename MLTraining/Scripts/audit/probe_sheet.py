# Audit, 22 Nov 2026: chosen sample frames with EVERY club the detector proposes drawn on them
# (head = numbered square, coloured by rank; a thin line to that proposal's grip), beside the path's
# point (yellow ring). Shows whether the right head was among the proposals when the path was wrong.
# Usage: python probe_sheet.py <weights.pt> <imgsz> <sample_path out dir> <analysis dir> <out.jpg> <n><code> ...
import json, os, sys
from PIL import Image, ImageDraw
from ultralytics import YOLO
weights, imgsz, out, analysis, dest = sys.argv[1], int(sys.argv[2]), sys.argv[3], sys.argv[4], sys.argv[5]
wanted = sys.argv[6:]
index = [r for r in json.load(open(os.path.join(out, 'index.json'))) if r.get('code')]
model = YOLO(weights)
TILE, CROP, COLS = int(os.environ.get("TILE", 400)), float(os.environ.get("CROP", 0.62)), int(os.environ.get("COLS", 5))
COLOURS = [(0, 255, 255), (255, 0, 255), (255, 140, 0), (120, 255, 120), (255, 255, 255)]
tiles, report = [], []
for w in wanted:
    r = next(r for r in index if f"{r['n']}{r['code']}" == w)
    path = os.path.join(out, 'frames', r['clip'], f"{r['frame']:05d}.jpg")
    im = Image.open(path); W, H = im.size
    res = model.predict(path, imgsz=imgsz, conf=0.08, iou=0.5, verbose=False, device='cpu')[0]
    cands = []
    if res.keypoints is not None and len(res.boxes):
        k = res.keypoints.xy.cpu().numpy()
        for i in range(len(res.boxes)):
            cands.append((float(res.boxes.conf[i]), k[i][2], k[i][0]))
    traj = {p['frameIndex']: p for p in json.load(open(os.path.join(analysis, r['clip'] + '_trajectory.json')))['points']}
    p = traj.get(r['frame'])
    c = (p['x'] * W, p['y'] * H) if p else (cands[0][1] if cands else (W / 2, H / 2))
    S = CROP * W; x0 = min(max(c[0] - S / 2, 0), W - S); y0 = min(max(c[1] - S / 2, 0), H - S); k_ = TILE / S
    t = im.crop((int(x0), int(y0), int(x0 + S), int(y0 + S))).resize((TILE, TILE), Image.LANCZOS); dr = ImageDraw.Draw(t)
    if p:
        x, y, rr = (c[0] - x0) * k_, (c[1] - y0) * k_, 0.016 * W * k_
        dr.ellipse((x - rr, y - rr, x + rr, y + rr), outline=(255, 230, 0), width=2)
    for rank, (conf, head, grip) in enumerate(cands[:5]):
        col = COLOURS[rank]
        hx, hy, gx, gy = (head[0] - x0) * k_, (head[1] - y0) * k_, (grip[0] - x0) * k_, (grip[1] - y0) * k_
        dr.line((gx, gy, hx, hy), fill=col, width=1)
        dr.rectangle((hx - 5, hy - 5, hx + 5, hy + 5), outline=col, width=1)
        dr.text((hx + 7, hy - 6), f"{rank + 1}:{conf:.2f}", fill=col)
    dr.rectangle((0, 0, 8 + 6 * len(w), 12), fill=(0, 0, 0)); dr.text((2, 0), w, fill=(255, 255, 255))
    tiles.append(t)
    report.append(f"{w}: " + ' ; '.join(f"c{c_:.2f} head({h[0]:.0f},{h[1]:.0f}) grip({g[0]:.0f},{g[1]:.0f})" for c_, h, g in cands[:5]) + (f" | path({c[0]:.0f},{c[1]:.0f})" if p else ' | no path point'))
sheet = Image.new('RGB', (COLS * TILE, ((len(tiles) + COLS - 1) // COLS) * TILE))
for i, t in enumerate(tiles): sheet.paste(t, ((i % COLS) * TILE, (i // COLS) * TILE))
sheet.save(dest, quality=88)
print('\n'.join(report))
