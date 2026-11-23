#!/usr/bin/env bash
# Stage 9: one training round, from reviewed labels to the 17 Nov comparison.
#   1. to_coco.py: the labels (less the rejected ones) letterboxed into 640 x 640 as the app sees them
#   2. build_mix.py: mixed with 3,000 of v10's own training images
#   3. finetune.py: v10's weights, the 10-epoch cosine schedule, stopped after STOP_AFTER epochs
#      (round 1 and 1c were best at epoch 1 and fell after); best.pt is the best epoch
#   4. score.py: on v10's validation and on the new frames' validation
#   5. ab_17nov.sh: v10 against the new model on the 17 Nov range clips (never trained on)
# Run it under `caffeinate -i`: this Mac sleeps overnight and training stops with it.
#
# Usage: STAGE9_WORK=<work folder> PD=<release PipelineDiagnostics> \
#        run_round.sh <round name> <labels.json> <rejected.txt> [STOP_AFTER, default 2]
# The work folder needs: frames/<clip>/<frame>.jpg (dump_for_labels.py) and v10/ (the Roboflow
# version 10 export, YOLOv8 format). Round 1c (v11): labels_round1.json with rejected_round1c.txt,
# both in MLTraining/Models/golf-club-keypoints-v11/training.
set -euo pipefail
: "${STAGE9_WORK:?set STAGE9_WORK to the stage 9 work folder}"
: "${PD:?set PD to a release PipelineDiagnostics binary}"
NAME=$1; LABELS=$2; REJECTED=$3; STOP_AFTER=${4:-2}
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
PY=$HOME/Projects/FlushedGolf/MLTraining/.quantize_venv/bin/python
# The weights to start from: version 10 unless BASE names another (round 2 started from version 11)
V10=${BASE:-$HOME/Projects/FlushedGolf/MLTraining/Models/golf-club-keypoints-v10/weights.pt}
W=$STAGE9_WORK; M=$W/$NAME/mix
cd "$W"
mkdir -p "$NAME"
"$PY" "$HERE/to_coco.py" "$LABELS" "$REJECTED" frames "$NAME/new.zip"
python3 "$HERE/build_mix.py" v10 "$NAME/new.zip" "$M"
"$PY" "$HERE/finetune.py" "$M/data.yaml" "$V10" "$W/runs" "$NAME" 10 1.0 10 1 > "$W/$NAME/train.log" 2>&1 &
TRAIN=$!
CSV="$W/runs/$NAME/results.csv"
until [ -f "$CSV" ] && [ "$(wc -l < "$CSV")" -gt "$STOP_AFTER" ]; do
  kill -0 $TRAIN 2>/dev/null || { echo "training ended early"; tail -5 "$W/$NAME/train.log"; exit 1; }
  sleep 30
done
sleep 20; kill $TRAIN || true; wait $TRAIN 2>/dev/null || true
cut -d, -f1-2,13-16 "$CSV"
BEST=$W/runs/$NAME/weights/best.pt
"$PY" "$HERE/score.py" "$BEST" "$M/data_valid_v10.yaml" "$NAME on v10 valid" 2>/dev/null | grep SCORE
"$PY" "$HERE/score.py" "$BEST" "$M/data_valid_new.yaml" "$NAME on new valid" 2>/dev/null | grep SCORE
rm -rf "$W/$NAME/ab"
bash "$HERE/ab_17nov.sh" "$BEST" "$W/$NAME/ab"
python3 "$HERE/compare_ab.py" "$W/$NAME/ab/jsonA" .json "$W/$NAME/ab/jsonB" | tail -3
