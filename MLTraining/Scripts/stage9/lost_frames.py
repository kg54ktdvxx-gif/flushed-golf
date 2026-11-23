# Frames in A's top-to-impact window where A accepted the detector's head and B did not:
# B's raw head (if any) against A's accepted head, in pixels of the frame's long side.
# Usage: python3 lost_frames.py <A json> <B json>   (PipelineDiagnostics --json results of one clip)
import json, sys, math
a_path, b_path = sys.argv[1:3]
A, B = json.load(open(a_path)), json.load(open(b_path))
t0, t1 = A['clubSwing']['top']['time'], A['clubSwing']['impact']['time']
def head(club):
    for c in (club or {}).get('components', []):
        if c['type'] == 'club-head':
            (x, y), (w, h) = c['boundingBox']; return (x + w/2, y + h/2), c['confidence']
    return None, None
rawB = B.get('rawClubObservations') or {}
rawA = A.get('rawClubObservations') or {}
print('frame  A src   B src    B raw?  dist(Braw,Ahead)  Bconf  Aconf')
for i in sorted(int(k) for k in A['frames'] if t0 <= A['frames'][k]['timestamp'] <= t1):
    fa, fb = A['frames'][str(i)], B['frames'].get(str(i), {})
    sa, sb = (fa.get('club') or {}).get('source'), (fb.get('club') or {}).get('source')
    if sa == sb: continue
    ha, ca = head(fa.get('club')); hb, cb = head(fb.get('club'))
    rb = rawB.get(str(i))
    ref = ha or (rawA.get(str(i)) or {}).get('position')
    pos = rb['position'] if rb else hb
    d = math.dist(pos, ref) * 1920 if pos and ref else None
    print(f"{i:5}  {sa or '-':7} {sb or '-':8} {'yes' if rb else 'no ':4}  {('%.0f px' % d) if d is not None else '-':>14}  {(rb or {}).get('confidence', cb) or 0:.2f}  {ca or 0:.2f}")
