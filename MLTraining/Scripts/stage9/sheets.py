# Stage 9: contact sheets of labelled frames, cropped around the club, for review by eye.
# Marks: head orange ring, grip green dot, shaft yellow dot, hands cyan cross, a rejected detector
# guess red X. Each cell is numbered; sheet N cell K is label id "N-K" in the index file.
#
# Usage: python sheets.py <labels.json> <frames dir> <out dir> [cells per sheet]
import json, os, sys
from PIL import Image, ImageDraw

labels_path, frames_dir, out_dir = sys.argv[1], sys.argv[2], sys.argv[3]
per = int(sys.argv[4]) if len(sys.argv) > 4 else 40
labels = json.load(open(labels_path))
os.makedirs(out_dir, exist_ok=True)
CELL, COLS = 180, 8
index = []
for s in range(0, len(labels), per):
    chunk = labels[s:s + per]
    rows = (len(chunk) + COLS - 1) // COLS
    sheet = Image.new('RGB', (COLS * CELL, rows * (CELL + 14)), 'black')
    dr = ImageDraw.Draw(sheet)
    for k, l in enumerate(chunk):
        img_path = os.path.join(frames_dir, l['clip'], f"{l['frame']:05d}.jpg")
        if not os.path.exists(img_path):
            continue
        im = Image.open(img_path).convert('RGB')
        W, H = im.size
        side = int(0.30 * W)
        cx, cy = l['head'][0] * W, l['head'][1] * H
        x0, y0 = int(cx - side / 2), int(cy - side / 2)
        crop = im.crop((x0, y0, x0 + side, y0 + side))
        cd = ImageDraw.Draw(crop)
        def at(p):
            return (p[0] * W - x0, p[1] * H - y0)
        if l.get('raw') and l['corrected']:
            x, y = at(l['raw']); cd.line((x - 9, y - 9, x + 9, y + 9), fill='red', width=3); cd.line((x - 9, y + 9, x + 9, y - 9), fill='red', width=3)
        if l.get('hands'):
            x, y = at(l['hands']); cd.line((x - 7, y, x + 7, y), fill='cyan', width=2); cd.line((x, y - 7, x, y + 7), fill='cyan', width=2)
        if l.get('shaft'):
            x, y = at(l['shaft']); cd.ellipse((x - 4, y - 4, x + 4, y + 4), fill='yellow')
        if l.get('grip'):
            x, y = at(l['grip']); cd.ellipse((x - 4, y - 4, x + 4, y + 4), fill='lime')
        x, y = at(l['head']); cd.ellipse((x - 12, y - 12, x + 12, y + 12), outline='orange', width=3)
        crop = crop.resize((CELL, CELL))
        r, c = divmod(k, COLS)
        sheet.paste(crop, (c * CELL, r * (CELL + 14) + 14))
        tag = f"{s // per + 1}-{k + 1} {'H' if l['kind'] == 'hard' else 'K'}{'x' if l['corrected'] else ''}"
        dr.text((c * CELL + 3, r * (CELL + 14) + 1), tag, fill='white')
        index.append({'id': f"{s // per + 1}-{k + 1}", 'clip': l['clip'], 'frame': l['frame']})
    sheet.save(os.path.join(out_dir, f"sheet_{s // per + 1:03d}.jpg"), quality=82)
json.dump(index, open(os.path.join(out_dir, 'index.json'), 'w'))
print('sheets', (len(labels) + per - 1) // per)
