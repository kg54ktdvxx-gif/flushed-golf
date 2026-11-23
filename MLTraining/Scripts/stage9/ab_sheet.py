# Stage 9: a contact sheet of one clip's downswing for version 10 (A) against a new model (B).
# Each cell is a crop around the heads, marked:
#   red ring     A's final head (the app's trail with version 10), letter = its source
#   green dot    B's raw detector head (before the motion and trail stages)
#   cyan ring    B's final head, letter = its source
# Usage: python3 ab_sheet.py <A json> <B json> <frames dir> <first> <last> <out.jpg>
import json, sys, os
from PIL import Image, ImageDraw

a_path, b_path, frames_dir, first, last, out = sys.argv[1:7]
A, B = json.load(open(a_path)), json.load(open(b_path))
CROP, CELL, COLS = 700, 300, 6

def head(d, i):
    club = (d['frames'].get(str(i)) or {}).get('club') or {}
    for c in club.get('components', []):
        if c['type'] == 'club-head':
            (x, y), (w, h) = c['boundingBox']
            return (x + w / 2, y + h / 2), (club.get('source') or '?')[0]
    return None, (club.get('source') or '-')[0]

cells = []
for i in range(int(first), int(last) + 1):
    p = os.path.join(frames_dir, f'{i:05d}.jpg')
    if not os.path.exists(p): continue
    im = Image.open(p).convert('RGB'); W, H = im.size
    ha, sa = head(A, i); hb, sb = head(B, i)
    rb = (B.get('rawClubObservations') or {}).get(str(i))
    pts = [q for q in (ha, hb, rb['position'] if rb else None) if q]
    if not pts: continue
    cx = sum(q[0] for q in pts) / len(pts) * W; cy = sum(q[1] for q in pts) / len(pts) * H
    x0 = int(min(max(cx - CROP / 2, 0), W - CROP)); y0 = int(min(max(cy - CROP / 2, 0), H - CROP))
    crop = im.crop((x0, y0, x0 + CROP, y0 + CROP))
    g = ImageDraw.Draw(crop)
    def at(q): return (q[0] * W - x0, q[1] * H - y0)
    if ha:
        x, y = at(ha); g.ellipse((x - 26, y - 26, x + 26, y + 26), outline='red', width=5)
    if hb:
        x, y = at(hb); g.ellipse((x - 16, y - 16, x + 16, y + 16), outline='cyan', width=5)
    if rb:
        x, y = at(rb['position']); g.ellipse((x - 7, y - 7, x + 7, y + 7), fill='lime')
    crop = crop.resize((CELL, CELL))
    g = ImageDraw.Draw(crop)
    label = f"{i} A:{sa} B:{sb}" + (f" raw {rb['confidence']:.2f}" if rb else '')
    g.rectangle((0, 0, CELL, 18), fill='black'); g.text((4, 3), label, fill='white')
    cells.append(crop)

rows = (len(cells) + COLS - 1) // COLS
sheet = Image.new('RGB', (COLS * CELL, rows * CELL), 'black')
for k, c in enumerate(cells):
    sheet.paste(c, ((k % COLS) * CELL, (k // COLS) * CELL))
sheet.save(out, quality=85)
print(out, len(cells), 'cells')
