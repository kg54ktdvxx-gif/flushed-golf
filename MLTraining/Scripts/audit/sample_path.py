# Audit, 22 Nov 2026: is the drawn club path on the club head?
#
# For each analysed swing, takes 15 moments spread over the swing (4 in the backswing, the top,
# 5 in the downswing, impact, 4 after it) and cuts the picture around the path's point at each,
# with the path's point as a yellow ring and the detector's own point (if it gave one on that
# frame) as a cyan cross. The tiles go on sheets, one swing per three rows:
#   row 1  B1 B2 B3 B4 T     (backswing, top)
#   row 2  D1 D2 D3 D4 D5    (downswing)
#   row 3  I  F1 F2 F3 F4    (impact, follow-through)
# and are judged by eye. An index of the tiles is written beside the sheets.
#
# Usage: python sample_path.py <analysis dir> <videos dir> <dump_list binary> <out dir> [every Nth clip]
import glob, json, os, subprocess, sys
from PIL import Image, ImageDraw

analysis, videos, tool, out = sys.argv[1:5]
every = int(sys.argv[5]) if len(sys.argv) > 5 else 1
TILE, CROP, RING = 220, 0.30, 0.016      # tile px; crop side and ring radius as shares of the picture's width
os.makedirs(os.path.join(out, 'frames'), exist_ok=True)

def moments(sw):
    a, t, i = sw['takeaway']['time'], sw['top']['time'], sw['impact']['time']
    m = [(f'B{k + 1}', a + f * (t - a)) for k, f in enumerate((0.20, 0.45, 0.70, 0.90))]
    m.append(('T', t))
    m += [(f'D{k + 1}', t + f * (i - t)) for k, f in enumerate((0.20, 0.40, 0.60, 0.80, 0.95))]
    m.append(('I', i))
    m += [(f'F{k + 1}', i + dt) for k, dt in enumerate((0.02, 0.06, 0.12, 0.20))]
    return m

index, tiles = [], []
paths = sorted(p for p in glob.glob(os.path.join(analysis, '*.json')) if not p.endswith('_trajectory.json'))
for number, path in enumerate(paths[::every]):
    name = os.path.basename(path)[:-5]
    d = json.load(open(path))
    sw = d.get('clubSwing')
    if not sw:
        index.append({'clip': name, 'swing': False}); continue
    frames, raw = d['frames'], d.get('rawClubObservations') or {}
    traj = {p['frameIndex']: p for p in json.load(open(path[:-5] + '_trajectory.json'))['points']}
    order = sorted(int(k) for k in frames)
    picks = []
    for code, t in moments(sw):
        i = min(order, key=lambda k: abs(frames[str(k)]['timestamp'] - t))
        if abs(frames[str(i)]['timestamp'] - t) > 0.03: i = None      # the clip ends before this moment
        picks.append((code, i))
    video = next((v for v in glob.glob(os.path.join(videos, name + '.*')) if v.lower().endswith(('.mov', '.mp4', '.m4v'))), None)
    fdir = os.path.join(out, 'frames', name)
    need = [i for _, i in picks if i is not None and not os.path.exists(os.path.join(fdir, f'{i:05d}.jpg'))]
    if need and video:
        subprocess.run([tool, video, fdir, ','.join(map(str, need))], check=True, capture_output=True)
    for code, i in picks:
        tile = Image.new('RGB', (TILE, TILE), (40, 40, 40))
        row = {'clip': name, 'n': number, 'view': d.get('cameraView'), 'code': code, 'frame': i, 'source': None}
        f = os.path.join(fdir, f'{i:05d}.jpg') if i is not None else None
        if f and os.path.exists(f):
            im = Image.open(f); W, H = im.size
            club = frames[str(i)].get('club') or {}
            head = any(c['type'] == 'club-head' for c in club.get('components', []))
            p = traj.get(i)
            row['source'] = (club.get('source') if head else None) or ('path only' if p else None)
            if p:
                cx, cy = p['x'] * W, p['y'] * H
            else:                                   # no point on this frame: centre on the nearest one
                near = min(traj, key=lambda k: abs(k - i)) if traj else None
                cx, cy = (traj[near]['x'] * W, traj[near]['y'] * H) if near is not None else (W / 2, H / 2)
            S = CROP * W
            x0 = min(max(cx - S / 2, 0), W - S); y0 = min(max(cy - S / 2, 0), H - S)
            tile = im.crop((int(x0), int(y0), int(x0 + S), int(y0 + S))).resize((TILE, TILE), Image.LANCZOS)
            dr = ImageDraw.Draw(tile); k = TILE / S
            if p:
                r = RING * W * k; x, y = (cx - x0) * k, (cy - y0) * k
                dr.ellipse((x - r, y - r, x + r, y + r), outline=(255, 230, 0), width=1)
            o = raw.get(str(i))
            if o:
                x, y = (o['position'][0] * W - x0) * k, (o['position'][1] * H - y0) * k
                dr.line((x - 5, y, x + 5, y), fill=(0, 255, 255), width=1); dr.line((x, y - 5, x, y + 5), fill=(0, 255, 255), width=1)
                row['raw'] = True
            row['hasPath'] = bool(p)
        dr = ImageDraw.Draw(tile)
        label = f"{number}{code} {(row['source'] or '-')[:5]}"
        dr.rectangle((0, 0, 8 + 6 * len(label), 12), fill=(0, 0, 0)); dr.text((2, 0), label, fill=(255, 255, 255))
        tiles.append(tile); index.append(row)

per_sheet = 30      # two swings
for s in range(0, len(tiles), per_sheet):
    chunk = tiles[s:s + per_sheet]
    sheet = Image.new('RGB', (5 * TILE, ((len(chunk) + 4) // 5) * TILE), (0, 0, 0))
    for k, t in enumerate(chunk): sheet.paste(t, ((k % 5) * TILE, (k // 5) * TILE))
    sheet.save(os.path.join(out, f'sheet{s // per_sheet + 1:02d}.jpg'), quality=88)
json.dump(index, open(os.path.join(out, 'index.json'), 'w'), indent=0)
print(len(tiles), 'tiles on', (len(tiles) + per_sheet - 1) // per_sheet, 'sheets;', sum(1 for r in index if r.get('swing') is False), 'clips without a swing')
