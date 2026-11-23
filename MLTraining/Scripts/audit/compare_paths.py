# Audit tools: the drawn path before and after a change, at the sampled moments of sample_path.py.
#
# For each moment: how far the new path's point is from the old one, and, where the by-eye
# verdicts give the head's place (judged17.json, "truth"), how far each is from the head.
# Moments judged on the head before and more than 25 px apart now are listed to be looked at; so
# are moments that gained or lost their point. Distances are in pixels of a 1080-wide picture.
# A frame the new run did not analyse takes the nearest it did, up to 3 frames away.
#
# Usage: python compare_paths.py <sample out dir> <before analysis dir> <after analysis dir> [judged.json]
import collections, json, os, sys

out, before_dir, after_dir = sys.argv[1:4]
judged = json.load(open(sys.argv[4])) if len(sys.argv) > 4 else {'EDGE': [], 'OFF': [], 'HIDDEN': [], 'NONE': [], 'truth': {}}
verdict = {}
for kind in ('EDGE', 'OFF', 'HIDDEN', 'NONE'):
    for tag in judged[kind]: verdict[tag] = kind
index = [r for r in json.load(open(os.path.join(out, 'index.json'))) if r.get('code') and r.get('frame') is not None]
cache = {}

def path(folder, clip):
    if (folder, clip) not in cache:
        f = os.path.join(folder, clip + '_trajectory.json')
        cache[(folder, clip)] = {p['frameIndex']: p for p in json.load(open(f))['points']} if os.path.exists(f) else None
    return cache[(folder, clip)]

def near(points, frame, reach=3):
    for d in range(reach + 1):
        for g in (frame - d, frame + d):
            if g in points: return points[g]
    return None

W, H = 1080, 1920
px = lambda p: (p['x'] * W, p['y'] * H)
dist = lambda a, b: ((a[0] - b[0]) ** 2 + (a[1] - b[1]) ** 2) ** 0.5
counts, listed, missing = collections.Counter(), [], set()
for r in index:
    tag = f"{r['n']}{r['code']}"; v = verdict.get(tag, 'ON')
    old, new = path(before_dir, r['clip']), path(after_dir, r['clip'])
    if old is None or new is None:
        missing.add(r['clip']); continue
    a, b = old.get(r['frame']), near(new, r['frame'])
    if tag in judged['truth']:
        scale = 1080 / (2160 if '3840' in r['clip'] else 1080)
        t = (judged['truth'][tag][0] * scale, judged['truth'][tag][1] * scale)
        listed.append(f"{tag:5} {v:6} from the head: before {round(dist(px(a), t)) if a else '-':>4} px, after {round(dist(px(b), t)) if b else '-':>4} px")
        continue
    if not a or not b:
        if a or b: listed.append(f"{tag:5} {v:6} point: before {'yes' if a else 'no'}, after {'yes' if b else 'no'}")
        counts[(r['view'], v, 'point gained' if b else ('point lost' if a else 'no point'))] += 1
        continue
    d = dist(px(a), px(b))
    counts[(r['view'], v, 'apart over 40' if d > 40 else ('15 to 40' if d > 15 else 'same within 15'))] += 1
    if d > 25: listed.append(f"{tag:5} {v:6} moved {d:4.0f} px")
for key in sorted(counts): print(f"{key[0]:8} {key[1]:6} {key[2]:15} {counts[key]}")
if missing: print('not in both runs:', ' '.join(sorted(missing)))
print('\n'.join(listed) if listed else 'nothing to look at')
