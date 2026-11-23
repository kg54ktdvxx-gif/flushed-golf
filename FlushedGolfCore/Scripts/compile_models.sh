#!/bin/bash
# Compile .mlpackage files to .mlmodelc for bundle embedding.
# Run this after updating any ML model in Resources/Models/.
#
# Pre-compiled models skip runtime compilation (0.5-3s per model),
# eliminating first-run-after-install latency entirely.

set -euo pipefail

MODELS_DIR="$(dirname "$0")/../Sources/FlushedGolfCore/Resources/Models"

# Active models used by the pipeline
ACTIVE_MODELS=(
    "GolfClubKeypoints"
    "SwingPhaseClassifier"
    "SwingPhaseTCN"
    "MotionAGFormer3DLifting"
    "MotionBERT3DLifting"
    "yolo26_ball_detection_v1"
)

echo "Compiling CoreML models..."
for model in "${ACTIVE_MODELS[@]}"; do
    src="$MODELS_DIR/${model}.mlpackage"
    dst="$MODELS_DIR/${model}.mlmodelc"

    if [ ! -d "$src" ]; then
        echo "  SKIP: $model.mlpackage not found"
        continue
    fi

    # Remove stale compiled model
    [ -d "$dst" ] && rm -rf "$dst"

    echo "  Compiling $model..."
    xcrun coremlcompiler compile "$src" "$MODELS_DIR" 2>&1 | sed 's/^/    /'
done

echo "Done. Pre-compiled models are ready for bundle embedding."
