// MARK: - SwingStartDetectorTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// The start detector is fed one synthetic swing at several sample rates. Because every
// threshold is in seconds, the detected start time must not depend on the rate.

import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("SwingStartDetector")
struct SwingStartDetectorTests {
    private static let shoulderCenter = CGPoint(x: 0.5, y: 0.35)
    private static let hipY: CGFloat = 0.6
    private static let addressWrist = CGPoint(x: 0.5, y: 0.65) // hands below the hips

    /// Still at address until `motionStart`, then the hands move right at `speed` normalized/s.
    private static func wrist(at t: TimeInterval, motionStart: TimeInterval, speed: CGFloat = 1.0) -> CGPoint {
        guard t > motionStart else { return addressWrist }
        let dx = speed * CGFloat(t - motionStart)
        return CGPoint(x: addressWrist.x + dx, y: addressWrist.y - dx * 0.5)
    }

    /// Runs the detector on the synthetic swing sampled at `rate`; returns the detected start time.
    private static func detectedStart(rate: Double, motionStart: TimeInterval, duration: TimeInterval = 1.0,
                                      configuration: SwingStartDetector.Configuration = .default) -> (time: TimeInterval?, frame: Int?)
    {
        var detector = SwingStartDetector(configuration: configuration)
        let frames = Int((duration * rate).rounded())
        for i in 0 ... frames {
            let t = Double(i) / rate
            let result = detector.update(
                frameIndex: i,
                timestamp: t,
                wristPosition: wrist(at: t, motionStart: motionStart),
                shoulderCenter: shoulderCenter,
                hipHeight: hipY
            )
            if result.swingStarted { return (result.startTimestamp, result.startFrame) }
        }
        return (nil, nil)
    }

    @Test("Start time agrees within one sample at 15, 30, 60 and 120 Hz")
    func startTimeIsRateInvariant() {
        let motionStart = 0.5
        for rate in [15.0, 30.0, 60.0, 120.0] {
            let detected = Self.detectedStart(rate: rate, motionStart: motionStart)
            let time = try? #require(detected.time, "\(Int(rate)) Hz: swing start not detected")
            guard let time else { continue }
            // Motion is reported from the last still sample, so the start is at most one sample early
            #expect(time <= motionStart + 1e-9 && time >= motionStart - 1.0 / rate - 1e-9,
                    "\(Int(rate)) Hz: start \(time) s, motion began at \(motionStart) s")
            #expect(detected.frame == Int((time * rate).rounded()), "\(Int(rate)) Hz: startFrame is the caller's frame index")
        }
    }

    @Test("Still at address is reached after the configured duration regardless of rate")
    func addressDetectionIsRateInvariant() {
        for rate in [15.0, 30.0, 60.0, 240.0] {
            var detector = SwingStartDetector()
            var reachedAt: TimeInterval?
            for i in 0 ... Int(rate) {
                let t = Double(i) / rate
                _ = detector.update(frameIndex: i, timestamp: t, wristPosition: Self.addressWrist,
                                    shoulderCenter: Self.shoulderCenter, hipHeight: Self.hipY)
                if detector.isInAddress { reachedAt = t; break }
            }
            let t = try? #require(reachedAt, "\(Int(rate)) Hz: address never detected")
            guard let t else { continue }
            let required = SwingStartDetector.Configuration.default.addressStabilityDuration
            #expect(t >= required - 1e-9 && t <= required + 1.0 / rate + 1e-9, "\(Int(rate)) Hz: address at \(t) s")
            #expect(abs(detector.currentStability - detector.requiredStabilityDuration) < 1.0 / rate + 1e-9)
        }
    }

    @Test("A brief waggle does not start the swing")
    func waggleIgnored() {
        var detector = SwingStartDetector()
        let rate = 60.0
        for i in 0 ... 90 {
            let t = Double(i) / rate
            // 20 ms twitch at t = 0.5 s (one sample), then still again
            let twitch = abs(t - 0.5) < 0.5 / rate
            let wrist = twitch ? CGPoint(x: 0.53, y: 0.65) : Self.addressWrist
            let result = detector.update(frameIndex: i, timestamp: t, wristPosition: wrist,
                                         shoulderCenter: Self.shoulderCenter, hipHeight: Self.hipY)
            #expect(!result.swingStarted, "twitch at \(t) s must not start the swing")
        }
        #expect(detector.isInAddress)
    }

    @Test("Hands held high are not address")
    func highHandsAreNotAddress() {
        var detector = SwingStartDetector()
        for i in 0 ... 60 {
            let t = Double(i) / 60
            _ = detector.update(frameIndex: i, timestamp: t, wristPosition: CGPoint(x: 0.5, y: 0.3),
                                shoulderCenter: Self.shoulderCenter, hipHeight: Self.hipY)
        }
        #expect(!detector.isInAddress)
    }

    @Test("Frame skipping does not change the decision")
    func frameSkipInvariant() {
        // Every frame at 240 fps vs every 4th frame of the same clip
        let full = Self.detectedStart(rate: 240, motionStart: 0.5)
        let skipped = Self.detectedStart(rate: 60, motionStart: 0.5)
        let fullTime = try? #require(full.time)
        let skippedTime = try? #require(skipped.time)
        if let fullTime, let skippedTime {
            #expect(abs(fullTime - skippedTime) <= 1.0 / 60 + 1e-9)
        }
    }

    @Test("Classifier address fast-track and backswing fast-track")
    func yoloFastTrack() {
        var detector = SwingStartDetector()
        // Address classified on every sample: stability accrues twice as fast
        for i in 0 ... 4 {
            _ = detector.update(frameIndex: i, timestamp: Double(i) / 60, wristPosition: Self.addressWrist,
                                shoulderCenter: Self.shoulderCenter, hipHeight: Self.hipY, yoloPhase: .address)
        }
        #expect(detector.isInAddress)
        // A classified backswing while at address starts the swing immediately
        let result = detector.update(frameIndex: 5, timestamp: 5.0 / 60, wristPosition: Self.addressWrist,
                                     shoulderCenter: Self.shoulderCenter, hipHeight: Self.hipY, yoloPhase: .toeUp)
        #expect(result.swingStarted)
        #expect(result.startFrame == 4)
    }
}
