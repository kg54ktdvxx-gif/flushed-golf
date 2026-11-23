# Test resources

`Package.swift` declares this folder as the test target's resources, so it has to exist for `FlushedGolfCoreTests` to build.

Local test videos (`*.mp4`) go here. They're gitignored (`.gitignore`: `FlushedGolfCore/Tests/**/Resources/*.mp4`) because of their size. Tests that need a video should skip when it's missing.

Versioned fixtures:
- `club_keypoint_ref_{address,takeaway,backswing}.jpg` and `club_keypoint_reference.json`, used by `ClubKeypointReferenceTests`. Since 23 Nov 2026 the frames are 640 × 640 crops, below the shoulders, of the owner's own down-the-line range swing of 17 Nov 2026 (no face; never trained on). They replaced three frames of another golfer from a public dataset. The JSON holds PyTorch keypoints from the shipped weights, `MLTraining/Models/golf-club-keypoints-v11/weights.pt`. If the club model is retrained, regenerate the JSON with the new weights.
