# Dumps the frames each label needs, one dump_list call per clip; skips clips already dumped.
# Usage: python3 dump_for_labels.py <labels.json> <videos dir> <frames dir> <dump_list binary>
import json, os, subprocess, sys, collections
labels_path, videos, frames, tool = sys.argv[1:5]
by_clip = collections.defaultdict(set)
for l in json.load(open(labels_path)):
    by_clip[l['clip']].add(l['frame'])
done = 0
for clip, wanted in sorted(by_clip.items()):
    out = os.path.join(frames, clip)
    have = {int(f[:5]) for f in os.listdir(out)} if os.path.isdir(out) else set()
    need = sorted(wanted - have)
    if not need: continue
    subprocess.run([tool, os.path.join(videos, clip + '.mov'), out, ','.join(map(str, need)), '0.92'],
                   check=True, stdout=subprocess.DEVNULL)
    done += 1
print('clips dumped', done, 'of', len(by_clip))
