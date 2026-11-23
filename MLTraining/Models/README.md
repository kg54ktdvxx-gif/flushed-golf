# Versioned models

The models the app ships, plus the sources needed to rebuild them. They are deliberately committed. In 2026 every trained model was lost because `.gitignore` kept `*.mlpackage/` and `*.pt` out of git and the only copies were on Google Drive.

## How models ship

The app ships **compiled** models (`.mlmodelc`), so phones never compile at first use.

| What | Where | Role |
|---|---|---|
| Training weights | `MLTraining/Models/<model>/weights.pt` | Re-export source |
| Core ML package | `MLTraining/Models/<model>/<Name>.mlpackage` | Source of truth for the app model |
| Compiled model | `FlushedGolfCore/Sources/FlushedGolfCore/Resources/Models/<Name>.mlmodelc` | What the app bundles (`Package.swift` copies `Resources/Models` verbatim) |
| Manifest | `MLTraining/Models/shipping-models.json` | Source and compiled fingerprints, Xcode version |

- **Changing or adding a model:**
  - put the `.mlpackage` here (it must be named exactly as the app loads it);
  - add or update its entry in `shipping-models.json`;
  - run `MLTraining/Scripts/compile_shipping_models.sh`;
  - commit the package, the `.mlmodelc` and the JSON together.
- **The script skips** a model whose source and compiled fingerprints both still match. `--force` recompiles anyway.
- **Why a script, not the build:** `.process` compiles an `.mlpackage` in Xcode builds but fails under `swift build`, with both SwiftPM build systems (verified 31 Oct 2026). That would break the Core tests and `PipelineDiagnostics`.
- **One compiled copy serves iOS and macOS.** A model compiled for iOS loads and predicts identically on macOS.
- **coremlc is not byte-deterministic.** `metadata.json` and `coremldata.bin` order the metadata keys differently on each run. `model.mil` and the weights are identical, and the weights are a byte copy of the package's `weight.bin`.
- **Guard tests** (Core, `swift test`):
  - `ShippedModelIntegrityTests`: the fingerprints match the manifest, the compiled weights equal the source weights, and no raw `.mlpackage` ships.
  - `ClubKeypointReferenceTests`: the shipped club model reproduces PyTorch keypoints within 3 px on 3 held-out frames.
  - Swapping in the stale Feb 2026 model fails both (verified).
- **Runtime fallback.** A model that still ships as `.mlpackage` is compiled once and cached by `CoreMLModelCache` under `Caches/com.flushedgolf.mlmodels/v2/<name>-<content fingerprint>-<compute units>.mlmodelc`. A changed package always recompiles.
  - Older builds cached models by name only (`Caches/<name>.mlmodelc`) or by build number. Those entries are purged on first use.
  - Copies found on this Mac on 31 Oct 2026 are in `MLTraining/Outputs/recovered_mac_caches_2026-02/` (gitignored).

## SwingPhaseClassifier and SwingPhaseTCN (compiled-only, restored 31 Oct 2026; removed from the app 23 Nov 2026)

**Removed on 23 Nov 2026** with `feature_norm_params.json`, their services and the CaddieSet figures: trained on GolfDB (non-commercial terms), they stood in the way of an App Store release, and the phases now come from the swing found from the club. The table below is history.

Both ship as `.mlmodelc` only. Their `.mlpackage` sources are lost; the compiled copies were found in this Mac's `~/Library/Caches` (the old name-only cache) and are backed up in `MLTraining/Outputs/recovered_mac_caches_2026-02/`. `shipping-models.json` records them with `source: null`, and `compile_shipping_models.sh` only checks that they are unchanged.

| | SwingPhaseClassifier | SwingPhaseTCN |
|---|---|---|
| Model | MobileNetV2 v2, 160×160 RGB → 9 phase logits, FP16, val_acc 86.7% (older than the lost v2b INT8) | TCN+MHSA v9, `pose_sequence [1,30,112]` → 9 logits, 96.3% (lost v10/v11 added portrait data) |
| Loader | `CNNSwingPhaseService` via `CoreMLModelCache` | `TCNSwingPhaseService` via `CoreMLModelCache` |
| Pairs with | — | `Resources/feature_norm_params.json` (v9). The v11 copy in `Resources/Models/` was never read and was removed on 18 Nov 2026 (in git history); `ModelCanaryTests` checks the v9 file and that no second copy returns |
| Checked | `ModelCanaryTests` pass; `PipelineDiagnostics` on the rebuilt swing clip gives Address → Toe Up → Mid Backswing → Top → Mid Downswing → Impact → Follow Through → Finish | Loads and runs; the pipeline flagged `TCN_OUTPUT_UNRELIABLE` on that clip, so phases came from the CNN. Needs labelled clips (Phase 1) to judge |
| Training data | GolfDB-derived (CC BY-NC); fine for the owner's own use | GolfDB-derived |

## golf-club-keypoints-v11 → `GolfClubKeypoints` (shipped 19 Nov 2026)

| | |
|---|---|
| App file | `FlushedGolfCore/Sources/FlushedGolfCore/Resources/Models/GolfClubKeypoints.mlmodelc` (compiled by the script) |
| Source package | `MLTraining/Models/golf-club-keypoints-v11/GolfClubKeypoints.mlpackage` (2.8 MB) |
| Source weights | `MLTraining/Models/golf-club-keypoints-v11/weights.pt` (5.4 MB, optimizer stripped; training paths and git details removed on 23 Nov 2026, tensors unchanged; sha256 `e413ef29d0fc7b5b…`) |
| Origin | v10 fine-tuned on this Mac (stage 9, round 1c), with the tools in `MLTraining/Scripts/stage9` |
| Training data | 3,000 of v10's training images (one per source image) and 947 frames from the 15 Nov two-camera swings, labelled from the app's own path and reviewed on contact sheets. The labels and the rejection lists are in `training/`. The frames aren't in git (they're the owner's footage) |
| Recipe | SGD, lr 0.001, no warm-up, first 10 layers frozen, batch norm held in evaluation mode, frames letterboxed into 640 × 640 as the app does. Best at epoch 1 of a 10-epoch cosine schedule |
| Architecture, input, output | As v10: YOLO11n-pose, INT8 mlProgram, `image` 640 × 640, `[1, 14, 8400]`, no NMS |

**Checked (19 Nov 2026):**
- **Validation:** v10's validation set gives box / pose mAP50 / pose mAP50-95 0.988 / 0.984 / 0.921, against v10's own 0.988 / 0.987 / 0.926. The new frames' validation gives 0.976 / 0.994 / 0.975.
- **17 Nov range clips, never trained on,** top to impact:
  - face-on, the detector's head is kept on 61.7% of frames against v10's 26.9%, and the median longest gap is 58 ms against 175;
  - from behind, 56.0% against 37.7%;
  - the same swing is found in all 18 clips, impact within 2 frames.
- **Head placement:**
  - at impact, within 2–3 px of v10, which is on the head;
  - in the backswing and downswing it sits up to 11 px lower than v10. By eye, v11 is on the head on 14 of 18 such frames, while v10 sits on the head's top edge or just past it.
- **Known gaps:**
  - from behind, both v10 and v11 mark a net post as the head at the top of some swings; the app rejects v11's;
  - slow takeaways are read late by the swing finder, whichever model is used (stage 9 notes).
- **Reference:** `club_keypoint_reference.json` was regenerated with v11. v11 scores the third reference frame at 0.59 (v10: 0.77), so `ClubKeypointReferenceTests` now checks the Core ML score against the reference, within 0.05, instead of a fixed 0.7 floor.
  - Against v10's reference it fails, as it should: keypoints 4–10 px off and scores 0.57 against 0.77.
  - On the 17 Nov clips, v11's median score on heads both models found is v10's within 0.01.

Re-export as for v10 (below), with this folder's `weights.pt`. The export from the stripped weights has the same `weight.bin` as the one tested on the 17 Nov clips.

## golf-club-keypoints-v10 (shipped until 19 Nov 2026; the base of v11)

| | |
|---|---|
| App file | Shipped as `GolfClubKeypoints.mlmodelc` until 19 Nov 2026 |
| Source package | `MLTraining/Models/golf-club-keypoints-v10/GolfClubKeypoints.mlpackage` (2.8 MB) |
| Source weights | `MLTraining/Models/golf-club-keypoints-v10/weights.pt` (5.7 MB, sha256 `3b96ef816f77defb…`) |
| Origin | Roboflow `testy-wdr4r/golf-club-keypoints-o6e44`, version 10 (5 Mar 2026), recovered 31 Oct 2026 |
| Architecture | YOLO11n-pose, 2.66M parameters, 300 epochs at 640 px |
| Classes / keypoints | 1 class `golf-club`; 3 keypoints in this order: grip, shaft_mid, club_head (`kpt_shape [3, 3]`) |
| Roboflow metrics | mAP50 98.84, precision 97.28, recall 96.58 |
| Training data | Version 10: 640×640 stretch, auto-orient; augmentation blur 3.5 px, cutout ×3 (10%), horizontal flip, mosaic, 3× outputs. Split 20,571 / 2,044 / 1,441 |
| CoreML | mlProgram, INT8 weights. Input `image` 640×640 RGB; output float32 `[1, 14, 8400]` (4 box + 1 class + 9 keypoint values × 8400 anchors), no NMS |

It is probably the model that shipped in March 2026 (the "v6-extremity" in older notes), but that can't be proven.

**Checked (31 Oct 2026):**
- Held-out test frame `gsa_c16a7401-frame_0094.jpg`: CoreML and PyTorch agree within ~0.002 on every keypoint (confidence 0.917 vs 0.918).
- Swing clip rebuilt from the Roboflow frames `gsa_luke_boshar_5_full_frame_0…44` (23 frames, every second frame of one down-the-line swing; frames 18, 20 and 42 are in the test split, the rest were trained on):
  - Swift `YOLOPoseClubDetectionService`, full frame vs PyTorch: median 0.7 px, worst 4.4 px (640 px frames). With the wrist crop: median 3.4 px, worst 9.8 px.
  - The club is detected in 23/23 frames (confidence 0.77–0.93), both in `PipelineDiagnostics` and in the iOS app on the simulator. The app's trail overlay lands on the club.
- **Stale-cache trap, fixed.** Until 31 Oct 2026 the loader compiled the `.mlpackage` at runtime and cached it as `~/Library/Caches/GolfClubKeypoints.mlmodelc`, keyed only by name.
  - A 12 Feb 2026 compile left in this Mac's Caches silently replaced v10 in every Swift test and `PipelineDiagnostics` run.
  - The fix is the compiled-model shipping and content-keyed cache described above.

### Re-export

```bash
uv venv --python 3.12 MLTraining/.quantize_venv
uv pip install --python MLTraining/.quantize_venv/bin/python -r MLTraining/requirements-coreml-export.txt
MLTraining/.quantize_venv/bin/python -c "from ultralytics import YOLO; YOLO('MLTraining/Models/golf-club-keypoints-v10/weights.pt').export(format='coreml', int8=True, nms=False, imgsz=640)"
```

Rename the exported `weights.mlpackage` to `GolfClubKeypoints.mlpackage` in this folder, then run `MLTraining/Scripts/compile_shipping_models.sh`. Also regenerate `FlushedGolfCore/Tests/FlushedGolfCoreTests/Resources/club_keypoint_reference.json` if the weights changed.

The pins matter. coremltools 9.0 was tested up to torch 2.7.0, and with torch 2.15 and NumPy 2.3 the export fails with "only 0-dimensional arrays can be converted to Python scalars".

### Re-download from Roboflow

`MLTraining/Scripts/post_training_v6.py --version 10` uses the Roboflow SDK's `/ptFile` endpoint. It needs the workspace's **private** API key in `ROBOFLOW_API_KEY`. The publishable `rf_…` key is rejected.
