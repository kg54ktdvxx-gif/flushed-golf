# Stage 9: scores weights on a data yaml's val list (pose and box mAP), on the Mac's GPU.
# Usage: python score.py <weights> <data.yaml> <label>
# Ultralytics writes its run folder under $STAGE9_WORK/runs/score (or ./runs/score).
import os, sys
from ultralytics import YOLO

w, data, label = sys.argv[1:4]
project = os.path.join(os.environ.get('STAGE9_WORK', '.'), 'runs')
r = YOLO(w).val(data=data, imgsz=640, batch=8, device='mps', plots=False, verbose=False,
                project=project, name='score', exist_ok=True)
print(f'SCORE {label}: box mAP50 {r.box.map50:.3f}  pose mAP50 {r.pose.map50:.3f}  pose mAP50-95 {r.pose.map:.3f}')
