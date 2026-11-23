# Audit, 22 Nov 2026: a closer look at chosen tiles of sample_path.py's index.
# Usage: python zoom.py <out dir of sample_path.py> <analysis dir> <out.jpg> <n><code> ...   e.g. 3T 3D1
import json, os, sys
from PIL import Image, ImageDraw
out, analysis, dest = sys.argv[1:4]; wanted = sys.argv[4:]
index = [r for r in json.load(open(os.path.join(out, 'index.json'))) if r.get('code')]
import os as _os
TILE, CROP, COLS = int(_os.environ.get("TILE", 330)), float(_os.environ.get("CROP", 0.16)), int(_os.environ.get("COLS", 4))
tiles = []
for w in wanted:
    r = next(r for r in index if f"{r['n']}{r['code']}" == w)
    d = json.load(open(os.path.join(analysis, r['clip'] + '.json')))
    traj = {p['frameIndex']: p for p in json.load(open(os.path.join(analysis, r['clip'] + '_trajectory.json')))['points']}
    im = Image.open(os.path.join(out, 'frames', r['clip'], f"{r['frame']:05d}.jpg")); W, H = im.size
    p = traj.get(r['frame']); o = (d.get('rawClubObservations') or {}).get(str(r['frame']))
    c = (p['x'] * W, p['y'] * H) if p else ((o['position'][0] * W, o['position'][1] * H) if o else (W / 2, H / 2))
    S = CROP * W; x0 = min(max(c[0] - S / 2, 0), W - S); y0 = min(max(c[1] - S / 2, 0), H - S); k = TILE / S
    t = im.crop((int(x0), int(y0), int(x0 + S), int(y0 + S))).resize((TILE, TILE), Image.LANCZOS); dr = ImageDraw.Draw(t)
    if p:
        x, y, rr = (c[0] - x0) * k, (c[1] - y0) * k, 0.016 * W * k
        dr.ellipse((x - rr, y - rr, x + rr, y + rr), outline=(255, 230, 0), width=1)
    if o:
        x, y = (o['position'][0] * W - x0) * k, (o['position'][1] * H - y0) * k
        dr.line((x - 7, y, x + 7, y), fill=(0, 255, 255), width=1); dr.line((x, y - 7, x, y + 7), fill=(0, 255, 255), width=1)
    dr.rectangle((0, 0, 8 + 6 * len(w), 12), fill=(0, 0, 0)); dr.text((2, 0), w, fill=(255, 255, 255))
    tiles.append(t)
sheet = Image.new('RGB', (COLS * TILE, ((len(tiles) + COLS - 1) // COLS) * TILE))
for i, t in enumerate(tiles): sheet.paste(t, ((i % COLS) * TILE, (i // COLS) * TILE))
sheet.save(dest, quality=90)
