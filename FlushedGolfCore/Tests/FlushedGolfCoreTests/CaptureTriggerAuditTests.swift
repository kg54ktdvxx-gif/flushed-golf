// MARK: - CaptureTriggerAuditTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// When would live capture have started recording this swing? Not a pass/fail test: with
// `CAPTURE_TRIGGER_FILES` set to `PipelineDiagnostics --json` reports (colon-separated), it replays
// each clip's pose through `SwingStartDetector` the way `CameraService` feeds it during a session
// (right wrist, shoulder centre, hip height, about 60 times a second) and prints when the detector
// says the swing started, against the takeaway and impact found from the club. Does nothing
// otherwise.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("Capture trigger audit")
struct CaptureTriggerAuditTests {
    @Test("Print when live capture would have started recording",
          .enabled(if: ProcessInfo.processInfo.environment["CAPTURE_TRIGGER_FILES"] != nil, "a tool: set CAPTURE_TRIGGER_FILES"))
    func audit() throws {
        let files = ProcessInfo.processInfo.environment["CAPTURE_TRIGGER_FILES"] ?? ""
        // Seconds of video kept from before the trigger (150 frames at 240 fps, CameraService)
        let preRoll = 150.0 / 240.0
        var lines: [String] = []
        for path in files.split(separator: ":").map(String.init) {
            let name = URL(fileURLWithPath: path).lastPathComponent
            guard let data = try? Data(contentsOf: URL(fileURLWithPath: path)),
                  let result = try? JSONDecoder().decode(SwingAnalysisResult.self, from: data),
                  let swing = result.clubSwing
            else {
                lines.append("\(name): could not be read, or no swing found")
                continue
            }
            var detector = SwingStartDetector(configuration: .default)
            var lastFed: TimeInterval = -1
            var fed = 0
            var triggers: [TimeInterval] = []
            for frame in result.frames.values.sorted(by: { $0.timestamp < $1.timestamp }) {
                // The live pose runs at about 60 Hz
                guard frame.timestamp - lastFed >= 1.0 / 60 - 1e-6 else { continue }
                guard let pose = frame.pose,
                      let wrist = pose.rightWrist, wrist.confidence > 0.3,
                      let leftShoulder = pose.leftShoulder, let rightShoulder = pose.rightShoulder,
                      let leftHip = pose.leftHip, let rightHip = pose.rightHip
                else { continue }
                lastFed = frame.timestamp
                fed += 1
                let update = detector.update(
                    frameIndex: frame.frameIndex,
                    timestamp: frame.timestamp,
                    wristPosition: CGPoint(x: CGFloat(wrist.x), y: CGFloat(wrist.y)),
                    shoulderCenter: CGPoint(
                        x: CGFloat(leftShoulder.x + rightShoulder.x) / 2,
                        y: CGFloat(leftShoulder.y + rightShoulder.y) / 2
                    ),
                    hipHeight: CGFloat(leftHip.y + rightHip.y) / 2
                )
                if update.swingStarted {
                    triggers.append(frame.timestamp)
                    detector.reset()
                }
            }
            let near = triggers.filter { $0 > swing.takeaway.time - 2 && $0 < swing.impact.time + 2 }
            let described = near.map { trigger in
                String(
                    format: "%+.2f s from takeaway (%+.2f s from impact; clip would start %.2f s %@ takeaway)",
                    trigger - swing.takeaway.time, trigger - swing.impact.time,
                    abs(trigger - preRoll - swing.takeaway.time),
                    trigger - preRoll < swing.takeaway.time ? "before" : "AFTER"
                )
            }
            lines.append(String(
                format: "%@: %d pose samples; takeaway %.2f s, impact %.2f s; triggers in the clip %d, near the swing %d",
                name, fed, swing.takeaway.time, swing.impact.time, triggers.count, near.count
            ))
            lines.append(described.isEmpty ? "   no trigger within 2 s of the swing" : "   " + described.joined(separator: "\n   "))
        }
        print("\n── Capture trigger audit ──\n" + lines.joined(separator: "\n") + "\n")
    }
}
