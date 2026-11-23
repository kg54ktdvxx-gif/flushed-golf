# Stage 9: version 10 (A) against a new club model (B) on the 17 Nov range clips, from the
# PipelineDiagnostics --json results of each.
# Per clip, over the analysed frames from the top to impact (A's window, so both are counted on
# the same frames):
#   det   - the detector's head was accepted (source `yolo`)
#   raw   - the detector gave a head at all, accepted or not (rawClubObservations or `yolo`)
#   motion- the head came from the moving picture instead (the detector missed or was rejected)
#   gap   - longest run of frames with no detector head accepted, in ms
# Also checks the found swing: top and impact times and the club path's phases.
#
# Usage: python3 compare_ab.py <A json dir> <A suffix e.g. .after.json> <B json dir>
import json, os, sys, glob, statistics

a_dir, a_suffix, b_dir = sys.argv[1:4]

def window_stats(d, t0, t1):
    frames, raw = d['frames'], d.get('rawClubObservations') or {}
    idxs = sorted(int(i) for i in frames if t0 <= frames[i]['timestamp'] <= t1)
    det = rawn = motion = 0
    gap = longest = 0
    last_t = None
    gap_start_t = None
    for i in idxs:
        f = frames[str(i)]
        club = f.get('club') or {}
        src = club.get('source')
        # A `yolo` club can have lost its head to the motion stage or the trail stage (it keeps
        # grip and shaft): only a club that still has a head counts, as in the batch tool's head rate
        has_head = any(c['type'] == 'club-head' for c in club.get('components', []))
        is_det = src == 'yolo' and has_head
        det += is_det
        rawn += bool(is_det or raw.get(str(i)))
        motion += src == 'motion' and has_head
        if is_det:
            if gap_start_t is not None:
                longest = max(longest, f['timestamp'] - gap_start_t)
            gap_start_t = None
            last_t = f['timestamp']
        elif gap_start_t is None:
            gap_start_t = last_t if last_t is not None else f['timestamp']
    if gap_start_t is not None and idxs:
        longest = max(longest, frames[str(idxs[-1])]['timestamp'] - gap_start_t)
    n = len(idxs)
    return {'n': n, 'det': det / n if n else 0, 'raw': rawn / n if n else 0,
            'motion': motion / n if n else 0, 'gap_ms': longest * 1000}

def swing(d):
    sw = d.get('clubSwing')
    if not sw: return None
    return {k: sw[k]['frameIndex'] for k in ('takeaway', 'top', 'impact') if sw.get(k)}

rows = []
for a_path in sorted(glob.glob(os.path.join(a_dir, '*' + a_suffix))):
    name = os.path.basename(a_path)[:-len(a_suffix)]
    b_path = os.path.join(b_dir, name + '.json')
    if not os.path.exists(b_path):
        print('missing B', name); continue
    A, B = json.load(open(a_path)), json.load(open(b_path))
    sa, sb = swing(A), swing(B)
    view = 'faceon' if 'faceon' in name or '_fo_' in name else 'dtl'
    if not sa:
        rows.append((name, view, None, None, sa, sb)); continue
    t0, t1 = A['clubSwing']['top']['time'], A['clubSwing']['impact']['time']
    rows.append((name, view, window_stats(A, t0, t1), window_stats(B, t0, t1), sa, sb))

print(f"{'clip':58} {'view':6} {'n':>4}  {'det A':>6} {'det B':>6}  {'raw A':>6} {'raw B':>6}  {'gap A':>6} {'gap B':>6}  swing")
by_view = {}
for name, view, a, b, sa, sb in rows:
    same = 'same' if sa == sb else f'A {sa} B {sb}'
    if a is None:
        print(f'{name:58} {view:6} no swing in A; B {sb}'); continue
    print(f"{name:58} {view:6} {a['n']:4}  {a['det']:6.1%} {b['det']:6.1%}  {a['raw']:6.1%} {b['raw']:6.1%}  {a['gap_ms']:6.0f} {b['gap_ms']:6.0f}  {same}")
    by_view.setdefault(view, []).append((a, b))
print()
for view, pairs in by_view.items():
    def m(side, key): return statistics.mean(p[side][key] for p in pairs)
    def med(side, key): return statistics.median(p[side][key] for p in pairs)
    print(f"{view:6} clips {len(pairs):2}  det {m(0,'det'):.1%} -> {m(1,'det'):.1%}   raw {m(0,'raw'):.1%} -> {m(1,'raw'):.1%}   "
          f"motion {m(0,'motion'):.1%} -> {m(1,'motion'):.1%}   median gap {med(0,'gap_ms'):.0f} -> {med(1,'gap_ms'):.0f} ms")
