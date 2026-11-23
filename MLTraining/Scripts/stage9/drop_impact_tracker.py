# Stage 9, round 1b: leave the motion stage's heads out of training around impact.
# Round 1 learned to put the head about 10 px low at impact (both views, 19 Nov 2026). The motion
# stage's heads there are the suspect: from behind it sits about 9 px past the head at impact, and its
# heads just after impact were 10-20 px off by eye. The detector is good there, so its own labels stay.
# Writes the reviewed rejections plus every "hard" (motion-sourced) label from the last quarter of the
# downswing to the end of the label window (0.15 s after impact).
# Usage: python3 drop_impact_tracker.py <labels.json> <rejected.txt> <json dir> <out rejected.txt>
import json, os, sys, collections

labels_path, rejected_path, json_dir, out_path = sys.argv[1:5]
DOWNSWING_SHARE = 0.75
rejected = [l.rstrip('\n') for l in open(rejected_path)]
already = {l.strip() for l in rejected if l.strip() and not l.startswith('#')}
cache, dropped, counts = {}, [], collections.Counter()
for l in json.load(open(labels_path)):
    key = f"{l['clip']}:{l['frame']}"
    if key in already: continue
    if l['clip'] not in cache:
        d = json.load(open(os.path.join(json_dir, l['clip'] + '.json')))
        sw = d['clubSwing']
        cache[l['clip']] = (sw['top']['time'], sw['impact']['time'], {int(k): f['timestamp'] for k, f in d['frames'].items()})
    t0, t1, times = cache[l['clip']]
    t = times[l['frame']]
    in_zone = t >= t0 + DOWNSWING_SHARE * (t1 - t0)
    counts[(l['kind'], 'impact zone' if in_zone else 'outside')] += 1
    if in_zone and l['kind'] == 'hard':
        dropped.append(key)
with open(out_path, 'w') as f:
    f.write('\n'.join(rejected) + '\n')
    f.write('# round 1b: motion-stage labels from the last quarter of the downswing to 0.15 s after impact\n')
    f.write('\n'.join(dropped) + '\n')
print(dict(counts), 'dropped', len(dropped))
