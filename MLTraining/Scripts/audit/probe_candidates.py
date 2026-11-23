# Audit, 22 Nov 2026: every club the detector proposes on a frame, not only the one the app keeps.
# Usage: python probe_candidates.py <weights.pt> <imgsz> <frame.jpg> ...
import sys
from ultralytics import YOLO
weights, imgsz, files = sys.argv[1], int(sys.argv[2]), sys.argv[3:]
model = YOLO(weights)
for f in files:
    r = model.predict(f, imgsz=imgsz, conf=0.05, iou=0.5, verbose=False, device='cpu')[0]
    out = []
    if r.keypoints is not None and len(r.boxes):
        k = r.keypoints.xy.cpu().numpy(); kc = r.keypoints.conf.cpu().numpy() if r.keypoints.conf is not None else None
        for i in range(len(r.boxes)):
            c = float(r.boxes.conf[i]); g, s, h = k[i]
            hc = f"{kc[i][2]:.2f}" if kc is not None else '-'
            out.append(f"c{c:.2f} head({h[0]:.0f},{h[1]:.0f} k{hc}) grip({g[0]:.0f},{g[1]:.0f})")
    print(f.split('/')[-2] + '/' + f.split('/')[-1][:-4], '|', ' ; '.join(out) or 'nothing')
