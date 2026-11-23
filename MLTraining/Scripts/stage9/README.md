# Stage 9: club model training on the Mac

These tools fine-tune the club keypoint model (`GolfClubKeypoints`) from version 10's weights on frames labelled from the app's own club path, then compare it with the shipped model on the 17 Nov range clips. They made version 11 (`MLTraining/Models/golf-club-keypoints-v11`), shipped 19 Nov 2026. The results, and why each setting is what it is, are in `Docs/session_logs/2026-11-18_session_001.md` ("Stage 9") and `Docs/LONG_TERM_PLAN_2026-11-18.md` (stage 9).

Work happens in a folder outside the repo, `$STAGE9_WORK`. Frames and swing videos are the owner's, and they stay out of git.

## Steps

1. **The app's path on the training clips.** Run a release `PipelineDiagnostics <clip> --json <work>/json/<clip>.json` on each clip of the two-camera swings of 15 Nov 2026 (the owner's footage, kept outside git).
2. **Labels:** `make_labels.py <work>/json <work>/labels.json`.
   - Each clip gives up to 6 "hard" frames, where the head came from the motion stage, and 2 frames the detector got right.
   - The window runs from 0.10 s before the top to 0.15 s after impact.
3. **Frames:**
   - build the dumper: `swiftc -O -o dump_list dump_list.swift`;
   - then `dump_for_labels.py <labels.json> <videos dir> <work>/frames ./dump_list`.
   - It uses AVAssetReader frame numbers, not ffmpeg's, so frames match the app's.
4. **Review by eye:** `sheets.py <labels.json> <work>/frames <work>/sheets`.
   - Write the wrong labels to a rejection list, one `clip:frame` per line (`#` for comments).
5. **Round 1c's rule:** `drop_impact_tracker.py`.
   - Leaves out motion-stage labels from the last quarter of the downswing to 0.15 s after impact.
   - Round 1 learned a 10 px low head at impact from them.
6. **Train and test:** `run_round.sh <name> <labels.json> <rejected.txt>` runs:
   - `to_coco.py`, `build_mix.py`, `finetune.py`, `score.py`;
   - then `ab_17nov.sh`;
   - then `compare_ab.py`.
   - Use `caffeinate -i`, because the Mac sleeps overnight.
7. **Checks:**
   - `compare_ab.py`: detector heads kept, raw hits, motion-stage share and longest gap from top to impact, plus found swings.
   - `lost_frames.py`: frames one model kept and the other didn't.
   - `ab_sheet.py`: both models' heads drawn on one clip's frames. Look before believing a rate.
     - "Kept" counts accepted heads even when they are wrong. On 17 Nov, v10's "hits" on one clip were on a net post.
8. **Ship:** follow `MLTraining/Models/README.md`.
   - export with `nms=False`, `int8=True`;
   - put the package in a new version folder, point `shipping-models.json` at it, and run `compile_shipping_models.sh`;
   - regenerate `club_keypoint_reference.json`;
   - run `ShippedModelIntegrityTests` and `ClubKeypointReferenceTests`.

Version 11's own inputs are in `MLTraining/Models/golf-club-keypoints-v11/training`: `labels_round1.json`, `rejected_on_review.txt` and `rejected_round1c.txt`.

## Settings that matter (fine-tuning YOLO11n-pose with Ultralytics 8.4)

- **Optimizer:**
  - name the optimizer (`SGD`), because with `optimizer='auto'` Ultralytics ignores `lr0` and picks its own rate;
  - use no warm-up, because its bias rate (0.1) is for training from scratch.
  - Together, these took v10's pose mAP50 from 0.98 to 0.43 in one epoch.
- **Batch norm:** hold it in evaluation mode (`finetune.py` with `bn_frozen 1`). Otherwise its statistics drift towards the letterboxed frames (44% black bar), and v10's own cases fall even with the backbone frozen.
- **Labels must look like v10's:**
  - boxes about 3 px outside the points;
  - all three keypoints labelled (the grip from the wrists where the detector gave none).
  - Ultralytics trains keypoint visibility from the mask, so missing points teach the model to hide them.
- **Letterbox the frames as the app does:** shrink with Lanczos, black bars, Vision's `.scaleFit`. v10 was trained "stretched to 640", which only matched because its images were square.
- **One epoch is the best** on these sets (about 17 min for about 5,000 images on the M2 Air); later epochs lose v10's cases. More compute wouldn't help a fine-tune this gentle. A full retrain on all the data would need a GPU.

## Round 2 (22 Nov 2026): tip-corrected labels from the 20 Nov swings. Not shipped.

- **Run:** `BASE=<v11 weights.pt> run_round.sh round2 labels_reviewed_tip_corrected.json - 2` (308 labels: 264 train, 44 held back, split by swing), work folder `TestResults/stage9-round2-2026-11-22`.
- **Stopped after one epoch.** The trainer grew to 19 GB of memory on this Mac during the second epoch and all but stopped (1 step every 2 minutes, swap full). Epoch 1 is kept as `round2/epoch1_best.pt` (pose mAP50 0.957 on the mix's validation).
- **Measured through the pipeline** on the 18 cut-out swings of 17 Nov (`../audit/ab_saved.sh`, then `tip_offset.py` and `compare_ab.py`):
  - past the tip at the top, from behind: 12.4 px → 5.5 px (31 and 32 frames, 9 clips); face on −2.0 → +4.3 px;
  - detector's head kept, top to impact: from behind 49.5% → 58.7%, face on 61.0% → 64.3%;
  - the same swing found in all 18 (takeaway within 4 frames, top and impact within 2).
- **Why not shipped:** the large misses at the top of the swing from behind are the app's choice between the model's proposals, not the labels (`Docs/AUDIT_2026-11-22.md`, 1.2 A). Of six such moments round 2 fixed two, left two and made two worse.
- **`tip_offset.py`** measures the head mark against the dark club on bright sky. The first 17 Nov baseline (+14.9 px, 4 clips) was drawn on the uncut videos with the cut clips' results; the figures above use matching frames and supersede it.
- **Next time:** train on a GPU, or find the memory growth first (`workers=0`, a smaller batch, emptying the MPS cache each epoch are untried).
