#!/usr/bin/env bash
# Stage 9: the 17 Nov range clips with the shipped club model (A) and a new one (B).
# Both runs use the same release PipelineDiagnostics; B gets its own copy of the resource bundle with
# only GolfClubKeypoints.mlmodelc swapped, so the app's shipped model is not touched.
#
# Usage: STAGE9_WORK=<work folder> PD=<release PipelineDiagnostics> ab_17nov.sh <new weights.pt> <out dir>
#   PD must have FlushedGolf_FlushedGolfCore.bundle beside it (swift build -c release puts it there).
# Writes <out>/batch_{A,B}.txt and clips_{A,B}/summary.csv (batch mode), and <out>/json{A,B}/<clip>.json
# (full results) for compare_ab.py:  python3 compare_ab.py <out>/jsonA .json <out>/jsonB
set -euo pipefail
: "${STAGE9_WORK:?set STAGE9_WORK to the stage 9 work folder}"
: "${PD:?set PD to a release PipelineDiagnostics binary}"
PY=$HOME/Projects/FlushedGolf/MLTraining/.quantize_venv/bin/python
CLIPS=$HOME/Projects/FlushedGolf/TestVideos/CaptureProbe/2026-11-17/range
WEIGHTS=$1; OUT=$2
BUNDLE="$(dirname "$PD")/FlushedGolf_FlushedGolfCore.bundle"
mkdir -p "$OUT"
# 1. Core ML, exported as the shipped model was (MLTraining/Models/README.md, "Re-export")
work="$OUT/export"; mkdir -p "$work"; cp "$WEIGHTS" "$work/weights.pt"
(cd "$work" && "$PY" -c "from ultralytics import YOLO; YOLO('weights.pt').export(format='coreml', int8=True, nms=False, imgsz=640)" > export.log 2>&1)
xcrun coremlc compile "$work/weights.mlpackage" "$work/compiled" --platform iOS --deployment-target 27.0 > /dev/null
# 2. Tool B: a copy of the tool next to a copy of the bundle holding the new model
mkdir -p "$OUT/toolB"
cp "$PD" "$OUT/toolB/PD"
cp -cR "$BUNDLE" "$OUT/toolB/"
M="$OUT/toolB/FlushedGolf_FlushedGolfCore.bundle/Contents/Resources/Models"
rm -rf "${M:?}/GolfClubKeypoints.mlmodelc"
cp -R "$work/compiled/weights.mlmodelc" "$M/GolfClubKeypoints.mlmodelc"
# 3. Batch runs (club detection rates per phase) and full results, each on its own clone of the clips
#    (batch mode skips symlinks; APFS clones cost nothing)
for v in A B; do
  d="$OUT/clips_$v"; mkdir -p "$d" "$OUT/json$v"
  cp -c "$CLIPS"/*.mov "$CLIPS"/*.json "$d/"
  tool="$PD"; [ "$v" = B ] && tool="$OUT/toolB/PD"
  "$tool" --batch "$d" --sidecar auto > "$OUT/batch_$v.txt" 2>&1
  for f in "$d"/*.mov; do
    n=$(basename "$f" .mov)
    "$tool" "$f" --sidecar auto --json "$OUT/json$v/$n.json" > "$OUT/json$v/$n.txt" 2>&1
  done
done
echo done
