# Stage 9: how far the detector's club head sits from the end of the club, measured in the picture.
#
# Found on 22 Nov 2026: at the top of the swing the head mark sat about 10 px past the club's tip
# (1080 x 1920 frames, 20 Nov range swings, from behind). This measures it, so a new model can be
# compared with the shipped one on the same frames.
#
# For each PipelineDiagnostics --json result with a found swing, takes the detector's own
# observations (`rawClubObservations`, before the gate and smoothing) from 0.15 s before the top to
# 0.10 s after it, up to PER_CLIP of them, and on each frame looks for the club as the one dark
# object on the line from the hands to the mark, against a bright plain background (sky). Frames
# where that fails are not measured: a dark background, no object on the line, or grey beyond the
# tip (a blurred, lit head where only the shaft is dark).
#
# Prints, per camera view: frames measured, and the mark's offset from the tip in pixels,
# across (dx) and down (dy) the picture and along the club (positive = past the tip).
#
# Usage: python tip_offset.py <json dir> <videos dir> <frames dir> <dump_list binary> [out.json]
import glob, json, os, subprocess, sys
import numpy as np
from PIL import Image
from scipy import ndimage

json_dir, videos, frames_dir, tool = sys.argv[1:5]
out_path = sys.argv[5] if len(sys.argv) > 5 else None
BEFORE_TOP, AFTER_TOP, PER_CLIP = 0.15, 0.10, 12
R = 70          # half the side of the square looked at around the mark, in pixels
DARKER = 70     # how much darker than the background the club must be

def wrists(pose):
    if not pose: return None
    k = pose['keypoints']
    pts = [k[i]['position'] for i in (9, 10) if i < len(k) and k[i]['confidence'] >= 0.3]
    if not pts: return None
    return [sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts)]

def measure(image, head, hands):
    """The mark's offset from the club's tip (dx, dy, along), or None when it can't be measured"""
    W, H = image.size
    hx, hy, gx, gy = head[0] * W, head[1] * H, hands[0] * W, hands[1] * H
    x0, y0 = int(hx - R), int(hy - R)
    d = np.array([hx - gx, hy - gy]); n = np.linalg.norm(d)
    if x0 < 0 or y0 < 0 or x0 + 2 * R > W or y0 + 2 * R > H or n < 60: return None
    d /= n
    lum = np.asarray(image.crop((x0, y0, x0 + 2 * R, y0 + 2 * R)).convert('RGB')).astype(float).mean(2)
    border = np.concatenate([lum[0], lum[-1], lum[:, 0], lum[:, -1]]); background = np.median(border)
    if background < 150: return None
    lab, count = ndimage.label(lum < background - DARKER)
    yy, xx = np.mgrid[0:2 * R, 0:2 * R]
    PX, PY = xx + x0 - hx, yy + y0 - hy
    AL, AC = PX * d[0] + PY * d[1], -PX * d[1] + PY * d[0]
    on_line = (np.abs(AC) < 8) & (AL > -60) & (AL < 5)
    best = None
    for i in range(1, count + 1):
        comp = lab == i
        if comp.sum() < 40: continue
        score = (comp & on_line).sum()
        if best is None or score > best[0]: best = (score, comp)
    if not best or best[0] < 25: return None
    comp = best[1] & (np.abs(AC) < 30)
    tip = np.percentile(AL[comp], 99)
    beyond = (np.abs(AC) < 8) & (AL > tip + 2) & (AL < tip + 22)
    if beyond.sum() and lum[beyond].mean() - background < -8: return None      # a grey head beyond the dark part
    end = comp & (AL > tip - 6)
    sx, sy = PX[end].mean(), PY[end].mean()
    if np.hypot(sx, sy) > 40: return None
    return -sx, -sy, -(sx * d[0] + sy * d[1])

rows = []
for path in sorted(p for p in glob.glob(os.path.join(json_dir, '*.json')) if not p.endswith('_trajectory.json')):
    name = os.path.basename(path)[:-5]
    d = json.load(open(path))
    sw, raw, frames = d.get('clubSwing'), d.get('rawClubObservations') or {}, d['frames']
    if not sw or not raw: continue
    t0, t1 = sw['top']['time'] - BEFORE_TOP, sw['top']['time'] + AFTER_TOP
    posed = [i for i in sorted(int(k) for k in frames) if frames[str(i)].get('pose')]
    picks = []
    for i in sorted(int(k) for k in raw):
        if str(i) not in frames or not (t0 <= frames[str(i)]['timestamp'] <= t1): continue
        near = min(posed, key=lambda j: abs(j - i)) if posed else None
        hands = wrists(frames[str(near)]['pose']) if near is not None and abs(near - i) <= 12 else None
        if hands: picks.append((i, raw[str(i)]['position'], hands))
    if len(picks) > PER_CLIP:
        step = len(picks) / PER_CLIP
        picks = [picks[int(k * step + step / 2)] for k in range(PER_CLIP)]
    if not picks: continue
    out_dir = os.path.join(frames_dir, name); os.makedirs(out_dir, exist_ok=True)
    need = [i for i, _, _ in picks if not os.path.exists(os.path.join(out_dir, f'{i:05d}.jpg'))]
    if need:
        video = next((v for v in glob.glob(os.path.join(videos, name + '.*')) if v.lower().endswith(('.mov', '.mp4', '.m4v'))), None)
        if not video: continue
        subprocess.run([tool, video, out_dir, ','.join(map(str, need))], check=True, capture_output=True)
    for i, head, hands in picks:
        frame = os.path.join(out_dir, f'{i:05d}.jpg')
        if not os.path.exists(frame): continue
        m = measure(Image.open(frame), head, hands)
        rows.append({'clip': name, 'frame': i, 'view': d.get('cameraView'), 'measured': m is not None,
                     'dx': m[0] if m else None, 'dy': m[1] if m else None, 'along': m[2] if m else None})

for view in sorted({r['view'] for r in rows} | {'all'}):
    sel = [r for r in rows if view == 'all' or r['view'] == view]
    got = [r for r in sel if r['measured']]
    if not got:
        print(f'TIP {view}: 0 of {len(sel)} frames measurable'); continue
    a = np.array([[r['dx'], r['dy'], r['along']] for r in got])
    med = np.median(a, axis=0)
    print(f"TIP {view}: {len(got)} of {len(sel)} frames, {len({r['clip'] for r in got})} clips | "
          f"dx {med[0]:+.1f} dy {med[1]:+.1f} | past the tip {med[2]:+.1f} px (p10 {np.percentile(a[:, 2], 10):+.1f}, p90 {np.percentile(a[:, 2], 90):+.1f})")
if out_path: json.dump(rows, open(out_path, 'w'))
