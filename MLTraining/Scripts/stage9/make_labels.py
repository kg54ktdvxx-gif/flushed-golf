# Stage 9: training labels for the club keypoint model, from the pipeline's own path.
#
# For each PipelineDiagnostics --json result with a found swing, takes the analysed frames from
# 0.10 s before the top to 0.15 s after impact and labels:
#   - club head: the pipeline's head when it came from the detector (accepted by the gate) or from
#     the moving picture (`motion`, where the detector missed or was rejected). Gap fills
#     (`interpolated`) are not used.
#   - grip and shaft middle: only where the detector gave them on that frame (visibility 2);
#     otherwise left unlabelled (visibility 0) so the model is not taught a guess.
#   - box: around the labelled points and the wrists, padded.
# Frames are "hard" when the head came from motion (the detector failed there) and "kept" when it
# came from the detector. Per clip: up to 6 hard frames (the corrected ones first, where the
# detector's own guess was rejected, then spread evenly over the window) and 2 kept frames.
#
# Usage: python3 make_labels.py <json dir> <out labels.json>
import json, os, sys, glob, collections

json_dir, out_path = sys.argv[1], sys.argv[2]
BEFORE_TOP, AFTER_IMPACT = 0.10, 0.15
HARD_PER_CLIP, KEPT_PER_CLIP, CORRECTED_FIRST = 6, 2, 3

def spread(items, n):
    """n items evenly spaced over the list, in order"""
    if len(items) <= n: return list(items)
    step = len(items) / n
    return [items[int(k * step + step / 2)] for k in range(n)]

def comp(club, kind):
    for c in club.get('components', []):
        if c['type'] == kind:
            # boundingBox is [[x, y] of the top-left corner, [width, height]]: the point is its centre
            (x, y), (w, h) = c['boundingBox']
            return [x + w / 2, y + h / 2], c['confidence']
    return None, None

def wrists(pose):
    if not pose: return None
    k = pose['keypoints']
    pts = [k[i]['position'] for i in (9, 10) if i < len(k) and k[i]['confidence'] >= 0.3]
    if not pts: return None
    return [sum(p[0] for p in pts) / len(pts), sum(p[1] for p in pts) / len(pts)]

labels, stats = [], collections.Counter()
for path in sorted(p for p in glob.glob(os.path.join(json_dir, '*.json')) if not p.endswith('_trajectory.json')):
    name = os.path.basename(path)[:-5]
    d = json.load(open(path))
    sw = d.get('clubSwing')
    if not sw:
        stats['no swing'] += 1
        continue
    t0, t1 = sw['top']['time'] - BEFORE_TOP, sw['impact']['time'] + AFTER_IMPACT
    frames = d['frames']
    raw = d.get('rawClubObservations') or {}
    idxs = sorted(int(i) for i in frames if t0 <= frames[i]['timestamp'] <= t1)
    # wrists on the nearest analysed frame that has a pose
    posed = [i for i in sorted(int(k) for k in frames) if frames[str(i)].get('pose')]
    def nearest_wrists(i):
        best = min(posed, key=lambda j: abs(j - i)) if posed else None
        return wrists(frames[str(best)]['pose']) if best is not None and abs(best - i) <= 12 else None
    chosen, kept_seen = [], 0
    for i in idxs:
        club = frames[str(i)].get('club')
        if not club: continue
        src = club.get('source')
        head, hconf = comp(club, 'club-head')
        if head is None or src not in ('yolo', 'motion'):
            stats[f'skip {src}' if head is not None else 'skip no head'] += 1
            continue
        if not (0.01 < head[0] < 0.99 and 0.01 < head[1] < 0.99):
            stats['skip edge'] += 1
            continue
        kind = 'hard' if src == 'motion' else 'kept'
        grip = shaft = None
        if src == 'yolo':
            grip, _ = comp(club, 'grip')
            shaft, _ = comp(club, 'shaft')
        hands = nearest_wrists(i)
        raw_here = raw.get(str(i))
        corrected = bool(raw_here and kind == 'hard')
        pts = [p for p in (head, grip, shaft, hands) if p]
        if len(pts) < 2:
            stats['skip no hands'] += 1
            continue
        xs, ys = [p[0] for p in pts], [p[1] for p in pts]
        pad = 0.03
        box = [max(0, min(xs) - pad), max(0, min(ys) - pad), min(1, max(xs) + pad), min(1, max(ys) + pad)]
        chosen.append({
            'clip': name, 'frame': i, 'kind': kind, 'corrected': corrected,
            'head': head, 'grip': grip, 'shaft': shaft, 'hands': hands, 'box': box,
            'raw': raw_here['position'] if raw_here else None,
        })
    hard = [l for l in chosen if l['kind'] == 'hard']
    corrected = spread([l for l in hard if l['corrected']], CORRECTED_FIRST)
    rest = [l for l in hard if l not in corrected]
    picked = corrected + spread(rest, HARD_PER_CLIP - len(corrected))
    picked += spread([l for l in chosen if l['kind'] == 'kept'], KEPT_PER_CLIP)
    chosen = sorted(picked, key=lambda l: l['frame'])
    for l in chosen: stats[l['kind']] += 1; stats['corrected'] += l['corrected']
    labels.extend(chosen)
    stats['clips'] += 1

json.dump(labels, open(out_path, 'w'))
print(dict(stats), 'labels', len(labels))
