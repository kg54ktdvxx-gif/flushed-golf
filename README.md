# Flushed Golf

An iPhone app for golf swing analysis, built as a learning project: computer vision, machine learning, on-device AI, data analysis, coding and user experience, through a sport I love.

It films a swing at 240 frames a second, notices each swing by itself, follows the club head and draws its path coloured by speed, measures tempo, draws the plane lines from behind, and gives one thing to work on with a drill. Everything runs on the phone: no account, no server, and no video leaves it unless you share one.

## What's here

| Folder | What it holds |
|---|---|
| `FlushedGolfApp/` | The iPhone app (SwiftUI, SwiftData; iOS 26 or later, iPhone only) and its tests |
| `FlushedGolfCore/` | The analysis: club tracking, swing finding, tempo, plane lines, coaching; a Swift package with its tests and the compiled club model |
| `MLTraining/Models/` | The club keypoint model (YOLO11n-pose): Core ML package, PyTorch weights and the labels of the fine-tune |
| `MLTraining/Scripts/stage9/`, `audit/` | The tools used to fine-tune the club model and to judge it on video frames |

## Building

Open `FlushedGolfApp/FlushedGolf.xcodeproj` in Xcode 27 and run the `FlushedGolf` scheme on an iPhone simulator. For a device, put your team in `FlushedGolfApp/Signing.local.xcconfig`:

```
DEVELOPMENT_TEAM = <your team ID>
```

The package's tests run with `cd FlushedGolfCore && swift test`. Tests that need swing videos skip when the videos aren't present; no video is included.

## Models and data

- The club detector is an Ultralytics YOLO11n-pose model, licensed AGPL-3.0, which is why this whole project is AGPL-3.0.
- It was trained on the author's own images and on the "Golf Swing Analyzer" dataset by bosharluke on Roboflow Universe (CC BY 4.0), then fine-tuned on frames of the author's own swings.
- Body pose comes from Apple's Vision framework. The coaching text is the app's own fixed wording, chosen from what it measured.

## Privacy

The app collects nothing. Its privacy policy is in the app (Settings › Privacy Policy). Questions: busiest-21.qualm@icloud.com.

## Licence

GNU Affero General Public License v3.0: see `LICENSE`.
