#!/usr/bin/env bash
# Audit, 22 Nov 2026: the 18 cut-out swings of 17 Nov (TestResults/live-replay/saved, the clips the
# app's own recorder would have saved) analysed by the shipped club model (A) and by another (B),
# with one release PipelineDiagnostics. B gets its own copy of the resource bundle with only
# GolfClubKeypoints.mlmodelc swapped, as in stage9/ab_17nov.sh, which runs the uncut 10 s clips.
#
# Frame numbers in the results are the cut clips' own: draw them on frames dumped from
# TestResults/live-replay/saved, never from the uncut videos (six of them start 0.5 to 2 s later).
#
# Usage: PD=<release PipelineDiagnostics> ab_saved.sh <new weights.pt> <out dir>
# Then:  python ../stage9/tip_offset.py <out>/jsonA TestResults/live-replay/saved <frames dir> <dump_list>
#        python3 ../stage9/compare_ab.py <out>/jsonA .json <out>/jsonB
set -euo pipefail
: "${PD:?set PD to a release PipelineDiagnostics binary}"
ROOT=$HOME/Projects/FlushedGolf
PY=$ROOT/MLTraining/.quantize_venv/bin/python
WEIGHTS=$1; OUT=$2
mkdir -p "$OUT/export" "$OUT/toolB" "$OUT/jsonA" "$OUT/jsonB"
cp "$WEIGHTS" "$OUT/export/weights.pt"
(cd "$OUT/export" && "$PY" -c "from ultralytics import YOLO; YOLO('weights.pt').export(format='coreml', int8=True, nms=False, imgsz=640)" > export.log 2>&1)
xcrun coremlc compile "$OUT/export/weights.mlpackage" "$OUT/export/compiled" --platform iOS --deployment-target 27.0 > /dev/null
cp "$PD" "$OUT/toolB/PD"
cp -cR "$(dirname "$PD")/FlushedGolf_FlushedGolfCore.bundle" "$OUT/toolB/"
M="$OUT/toolB/FlushedGolf_FlushedGolfCore.bundle/Contents/Resources/Models"
rm -rf "${M:?}/GolfClubKeypoints.mlmodelc"; cp -R "$OUT/export/compiled/weights.mlmodelc" "$M/GolfClubKeypoints.mlmodelc"
for f in "$ROOT"/TestResults/live-replay/saved/*.mov; do
  n=$(basename "$f" .mov)
  nice -n 5 "$OUT/toolB/PD" "$f" --json "$OUT/jsonB/$n.json" > "$OUT/jsonB/$n.txt" 2>&1 || echo "B failed $n"
  nice -n 5 "$PD" "$f" --json "$OUT/jsonA/$n.json" > "$OUT/jsonA/$n.txt" 2>&1 || echo "A failed $n"
done
echo AB_DONE "$(ls "$OUT"/jsonA/*.json | wc -l)" "$(ls "$OUT"/jsonB/*.json | wc -l)"
