# Audit tools: the frames where another of the club detector's proposals than its most confident
# became the club (the motion stage's choice, saved with `PipelineDiagnostics --dump-trail-inputs`
# as `proposalFrames`), drawn with the most confident (red x) and the one taken (green +), to be
# judged by eye. Each tile's label gives the frame, the two confidences and, after "s", the share
# of the pixels under each that was changing.
#
# With `runs` as the last argument every run of changed frames (frames within 8 of each other) is
# shown by its first, middle and last frame, so that each thing done is looked at once.
#
# Usage: python changed_choice.py <inputs dir> <videos dir> <dump_list> <out.jpg> [most per clip, default 3 | runs]
import glob, json, os, subprocess, sys
from PIL import Image, ImageDraw
choices, videos, tool, dest = sys.argv[1:5]
by_run = len(sys.argv) > 5 and sys.argv[5] == 'runs'
per_clip = int(sys.argv[5]) if len(sys.argv) > 5 and not by_run else 3
TILE, CROP, COLS = 300, 0.3 if by_run else 0.5, 6
tiles, listed = [], []
for number, p in enumerate(sorted(glob.glob(os.path.join(choices, '*.inputs.json')))):
    clip = os.path.basename(p)[:-len('.inputs.json')]
    changed = [{'frameIndex': f['frameIndex'], 'from': f['proposals'][0]['position'], 'fromConfidence': f['proposals'][0]['confidence'],
                'to': f['proposals'][f['taken']]['position'], 'toConfidence': f['proposals'][f['taken']]['confidence'],
                'support': (f['proposals'][0].get('support'), f['proposals'][f['taken']].get('support'))}
               for f in json.load(open(p)).get('proposalFrames') or [] if f.get('taken')]
    if not changed: continue
    step = max(1, len(changed) // per_clip)
    picks = changed[step // 2::step][:per_clip]
    if by_run:
        runs = []
        for c in changed:
            if runs and c['frameIndex'] - runs[-1][-1]['frameIndex'] <= 8: runs[-1].append(c)
            else: runs.append([c])
        picks = [r[i] for r in runs for i in sorted({0, len(r) // 2, len(r) - 1})]
    video = next((v for v in glob.glob(os.path.join(videos, clip + '.*')) if v.lower().endswith(('.mov', '.mp4', '.m4v'))), None)
    out = os.path.join(os.path.dirname(dest), 'choice_frames', clip)
    need = [c['frameIndex'] for c in picks if not os.path.exists(os.path.join(out, f"{c['frameIndex']:05d}.jpg"))]
    if need: subprocess.run([tool, video, out, ','.join(map(str, need))], check=True, capture_output=True)
    listed.append(f"{number}: {clip[-34:]} {len(changed)} changed, frames {changed[0]['frameIndex']}..{changed[-1]['frameIndex']}")
    for c in picks:
        im = Image.open(os.path.join(out, f"{c['frameIndex']:05d}.jpg")); W, H = im.size
        ax, ay, bx, by = c['from'][0] * W, c['from'][1] * H, c['to'][0] * W, c['to'][1] * H
        cx, cy = (ax + bx) / 2, (ay + by) / 2
        S = min(W, max(CROP * W, 1.6 * max(abs(ax - bx), abs(ay - by)) + 0.15 * W))
        x0 = min(max(cx - S / 2, 0), W - S); y0 = min(max(cy - S / 2, 0), H - S); k = TILE / S
        t = im.crop((int(x0), int(y0), int(x0 + S), int(y0 + S))).resize((TILE, TILE), Image.LANCZOS); dr = ImageDraw.Draw(t)
        x, y = (ax - x0) * k, (ay - y0) * k
        dr.line((x - 8, y - 8, x + 8, y + 8), fill=(255, 60, 60), width=2); dr.line((x - 8, y + 8, x + 8, y - 8), fill=(255, 60, 60), width=2)
        x, y = (bx - x0) * k, (by - y0) * k
        dr.line((x - 10, y, x + 10, y), fill=(80, 255, 120), width=2); dr.line((x, y - 10, x, y + 10), fill=(80, 255, 120), width=2)
        under = ' s' + '>'.join('-' if v is None else f'{v:.2f}' for v in c['support'])
        label = f"{number} f{c['frameIndex']} {c['fromConfidence']:.2f}>{c['toConfidence']:.2f}{under}"
        dr.rectangle((0, 0, 8 + 6 * len(label), 12), fill=(0, 0, 0)); dr.text((2, 0), label, fill=(255, 255, 255))
        tiles.append(t)
per = COLS * 5
for s in range(0, len(tiles), per):
    chunk = tiles[s:s + per]
    sheet = Image.new('RGB', (COLS * TILE, ((len(chunk) + COLS - 1) // COLS) * TILE))
    for i, t in enumerate(chunk): sheet.paste(t, ((i % COLS) * TILE, (i // COLS) * TILE))
    sheet.save(dest.replace('.jpg', f'_{s // per + 1}.jpg'), quality=88)
print('\n'.join(listed)); print(len(tiles), 'tiles')
