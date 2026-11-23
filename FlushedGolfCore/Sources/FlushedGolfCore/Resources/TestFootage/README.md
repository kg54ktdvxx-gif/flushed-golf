# Test Footage

This directory contains test video footage for swing analysis development and testing.

## Directory Structure

```
Video Test Footage/
├── Pro/
│   ├── Pro_Test.mov          # Primary professional reference swing
│   ├── Pro_Driver_DTL.mov    # Pro driver, down-the-line view
│   └── Pro_Iron_FaceOn.mov   # Pro iron, face-on view
├── Amateur/
│   ├── Amateur_1.mov         # Amateur swing sample 1
│   ├── Amateur_2.mov         # Amateur swing sample 2
│   └── Amateur_Slice.mov     # Amateur with slice fault
└── Edge Cases/
    ├── LowLight.mov          # Low lighting conditions
    ├── PartialFrame.mov      # Partially visible golfer
    └── FastTempo.mov         # Very fast tempo swing
```

## Video Requirements

### Format
- **Preferred**: MOV (H.264/HEVC)
- **Also supported**: MP4, M4V
- **Frame rate**: 60fps minimum, 120fps or 240fps preferred for timing accuracy
- **Resolution**: 1080p minimum, 4K preferred

### Camera Setup
- **Face-on view**: Camera perpendicular to target line, facing golfer
- **Down-the-line view**: Camera behind golfer, along target line
- **Height**: Camera at hip height
- **Distance**: Full swing visible with some margin

### Content Guidelines
- Full swing from address to finish
- Golfer fully visible (head to feet)
- Stable camera (tripod recommended)
- Good lighting (outdoor daylight or well-lit indoor)
- No obstructions between camera and golfer

## Known Videos

| Video | Category | Camera Angle | Club | Expected Faults |
|-------|----------|--------------|------|-----------------|
| Pro_Test | Pro | Face-on | Driver | None/minimal |
| Pro_Driver_DTL | Pro | Down-the-line | Driver | None/minimal |
| Pro_Iron_FaceOn | Pro | Face-on | 7-Iron | None/minimal |
| Amateur_1 | Amateur | Face-on | Driver | Early extension, Over the top |
| Amateur_2 | Amateur | Face-on | Iron | Stalled hips, Loss of posture |
| Amateur_Slice | Amateur | Down-the-line | Driver | Over the top, Open face |
| LowLight | Edge Case | Face-on | Any | N/A (robustness test) |
| PartialFrame | Edge Case | Face-on | Any | N/A (robustness test) |
| FastTempo | Edge Case | Face-on | Driver | Rushed tempo |

## Usage in Tests

```swift
import FlushedGolfCore

// Load a specific video
let proVideo = TestVideoCatalog.url(for: .proTest)

// Load all amateur videos
let amateurVideos = TestVideoLoader.shared.loadAmateurVideos()

// Discover all available videos
let allVideos = TestVideoCatalog.discoverVideos()

// Print diagnostics
TestVideoLoader.shared.printDiagnostics()
```

## Adding New Test Videos

1. Place video file in appropriate category subdirectory
2. Add enum case to `TestVideoCatalog.KnownVideo` if it should be a known video
3. Update expected faults if applicable
4. Run `TestVideoLoader.shared.printDiagnostics()` to verify discovery

## Expected Results

### Pro Swings
- X-Factor: 40-55°
- Hip rotation at impact: 30-45°
- Tempo ratio: 2.8-3.2:1
- Kinematic sequence: 80-100

### Amateur Swings
- X-Factor: 20-40°
- Hip rotation at impact: 15-35°
- Tempo ratio: 2.0-4.0:1
- Kinematic sequence: 40-75

## Privacy Note

Test videos should not contain identifiable individuals without consent. For public test datasets, use videos where the subject has consented to usage for software testing purposes.
