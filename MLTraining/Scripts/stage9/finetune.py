# Stage 9: fine-tune version 10's club keypoint model on the Mac (MPS).
# Starts from version 10's weights. Ultralytics' own augmentation is on (flip, HSV, scale,
# translate, mosaic), as for any YOLO training.
# A gentle fine-tune, because the first try wrecked version 10 in one epoch (pose mAP50 0.98 -> 0.43):
#   - optimizer named: with 'auto', Ultralytics ignores lr0 and picks its own rate;
#   - no warm-up: its bias rate (0.1) is meant for a model trained from scratch;
#   - the backbone (first FREEZE layers) frozen;
#   - with BN_FROZEN, every batch-norm layer kept in evaluation mode, so its running statistics
#     stay version 10's. Otherwise they drift towards the new frames (each is 44% black bar), and
#     version 10's own validation fell even with every layer but the head frozen.
#
# Usage: python finetune.py <data.yaml> <v10 weights.pt> <project dir> <run name> <epochs>
#                           [fraction] [freeze] [bn_frozen 0/1] [lr0]
import sys, time
import torch.nn as nn
from ultralytics import YOLO

data, weights, project, name, epochs = sys.argv[1:6]
fraction = float(sys.argv[6]) if len(sys.argv) > 6 else 1.0
FREEZE = int(sys.argv[7]) if len(sys.argv) > 7 else 10
BN_FROZEN = (sys.argv[8] == '1') if len(sys.argv) > 8 else False
LR0 = float(sys.argv[9]) if len(sys.argv) > 9 else 0.001

def hold_batch_norm(trainer):
    for m in trainer.model.modules():
        if isinstance(m, nn.BatchNorm2d):
            m.eval()

model = YOLO(weights)
if BN_FROZEN:
    model.add_callback('on_train_epoch_start', hold_batch_norm)
    model.add_callback('on_train_batch_start', hold_batch_norm)
start = time.time()
model.train(
    data=data, epochs=int(epochs), imgsz=640, batch=8, device='mps', workers=2,
    optimizer='SGD', lr0=LR0, lrf=0.1, momentum=0.937, warmup_epochs=0, freeze=FREEZE,
    cos_lr=True, patience=0,
    project=project, name=name, exist_ok=True, fraction=fraction,
    plots=False, verbose=True, seed=9, deterministic=False, amp=False,
)
print(f'TRAIN_SECONDS {time.time() - start:.0f}')
