#!/usr/bin/env bash
# Compile the Core ML models the app ships and record their fingerprints.
#
# The app ships compiled models (.mlmodelc) in FlushedGolfCore/Sources/FlushedGolfCore/Resources/Models,
# so phones never compile at first use. SwiftPM cannot compile an .mlpackage under `swift build`
# (verified 31 Oct 2026, both build systems), so compilation happens here instead.
# The .mlpackage under MLTraining/Models is the source of truth; see MLTraining/Models/README.md.
#
# For each entry in MLTraining/Models/shipping-models.json this script compiles `source` with
# coremlc and writes sourceSHA256, compiledSHA256 and compiledWith back into the JSON.
# ShippedModelIntegrityTests fails if either fingerprint no longer matches.
#
# Fingerprint (must match FlushedGolfCore/Sources/FlushedGolfCore/Utilities/ModelFingerprint.swift):
# `shasum -a 256` of every regular file except .DS_Store, sorted by relative path in byte order,
# then SHA-256 of those lines.
#
# coremlc is not byte-deterministic: metadata.json and coremldata.bin list the model's metadata keys
# in a different order on every run (model.mil and the weights are identical). So a model whose
# source and compiled fingerprints both still match the record is skipped, to avoid churning git.
#
# Usage: MLTraining/Scripts/compile_shipping_models.sh [--force]

set -euo pipefail

FORCE=0
if [[ "${1:-}" == "--force" ]]; then
    FORCE=1
elif [[ $# -gt 0 ]]; then
    echo "usage: $0 [--force]" >&2
    exit 2
fi

REPO_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)"
MANIFEST="$REPO_ROOT/MLTraining/Models/shipping-models.json"
OUT_DIR="$REPO_ROOT/FlushedGolfCore/Sources/FlushedGolfCore/Resources/Models"

fingerprint() {
    (cd "$1" && find . -type f ! -name .DS_Store | sed 's#^\./##' | LC_ALL=C sort \
        | while IFS= read -r f; do shasum -a 256 "$f"; done | shasum -a 256 | cut -d' ' -f1)
}

manifest_field() { # <index> <field>
    python3 -c 'import json, sys; print(json.load(open(sys.argv[1]))[int(sys.argv[2])][sys.argv[3]])' \
        "$MANIFEST" "$1" "$2"
}

COMPILED_WITH="$(xcodebuild -version | paste -sd ' ' -)"
COUNT="$(python3 -c 'import json, sys; print(len(json.load(open(sys.argv[1]))))' "$MANIFEST")"

for ((i = 0; i < COUNT; i++)); do
    name="$(manifest_field "$i" name)"
    source_rel="$(manifest_field "$i" source)"

    # Compiled-only entries (source null): the .mlpackage is lost and the .mlmodelc is the
    # source of record. Only check that it is still the recorded one.
    if [[ "$source_rel" == "None" ]]; then
        if [[ "$(fingerprint "$OUT_DIR/$name.mlmodelc")" == "$(manifest_field "$i" compiledSHA256)" ]]; then
            echo "$name: compiled-only, unchanged"
        else
            echo "error: $name.mlmodelc differs from shipping-models.json and has no source to recompile from" >&2
            exit 1
        fi
        continue
    fi
    source="$REPO_ROOT/$source_rel"

    if [[ ! -d "$source" ]]; then
        echo "error: source package not found: $source" >&2
        exit 1
    fi
    if [[ "$(basename "$source" .mlpackage)" != "$name" ]]; then
        echo "error: $source must be named $name.mlpackage (the app looks the model up by name)" >&2
        exit 1
    fi

    shipped="$OUT_DIR/$name.mlmodelc"
    if [[ $FORCE -eq 0 && -d "$shipped" \
        && "$(fingerprint "$source")" == "$(manifest_field "$i" sourceSHA256)" \
        && "$(fingerprint "$shipped")" == "$(manifest_field "$i" compiledSHA256)" ]]; then
        echo "$name: up to date"
        continue
    fi

    work="$(mktemp -d)"
    trap 'rm -rf "$work"' EXIT
    xcrun coremlc compile "$source" "$work" --platform iOS --deployment-target 27.0 > /dev/null
    rm -rf "$OUT_DIR/$name.mlmodelc"
    mv "$work/$name.mlmodelc" "$OUT_DIR/$name.mlmodelc"
    rm -rf "$work"
    trap - EXIT

    source_sha="$(fingerprint "$source")"
    compiled_sha="$(fingerprint "$OUT_DIR/$name.mlmodelc")"

    python3 - "$MANIFEST" "$i" "$source_sha" "$compiled_sha" "$COMPILED_WITH" << 'EOF'
import json, sys
path, index, source_sha, compiled_sha, compiled_with = sys.argv[1:6]
entries = json.load(open(path))
entry = entries[int(index)]
entry["sourceSHA256"] = source_sha
entry["compiledSHA256"] = compiled_sha
entry["compiledWith"] = compiled_with
with open(path, "w") as f:
    json.dump(entries, f, indent=2)
    f.write("\n")
EOF

    echo "$name: source $source_sha"
    echo "$name: compiled $compiled_sha -> ${OUT_DIR#"$REPO_ROOT/"}/$name.mlmodelc"
done
