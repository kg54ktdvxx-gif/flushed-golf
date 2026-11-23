// MARK: - SwingPhaseService+SequenceAnalysis.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Extensions for analyzing swing phase sequences

import Foundation

// MARK: - SwingPhase Sequence Analysis Extensions

extension SwingPhaseSequence {
    /// Calculate backswing duration in seconds
    public var backswingDuration: TimeInterval? {
        guard let addressDetection = detections.first(where: { $0.phase == .address }),
              let topDetection = detections.first(where: { $0.phase == .top }) else {
            return nil
        }
        return topDetection.timestamp - addressDetection.timestamp
    }

    /// Calculate downswing duration in seconds
    public var downswingDuration: TimeInterval? {
        guard let topDetection = detections.first(where: { $0.phase == .top }),
              let impactDetection = detections.first(where: { $0.phase == .impact }) else {
            return nil
        }
        return impactDetection.timestamp - topDetection.timestamp
    }

    /// Calculate tempo ratio (backswing / downswing)
    public var tempoRatio: Float? {
        guard let backswing = backswingDuration,
              let downswing = downswingDuration,
              downswing > 0 else {
            return nil
        }
        return Float(backswing / downswing)
    }

    /// Get frame rate from detections
    public var estimatedFrameRate: Double? {
        guard let first = detections.first,
              let last = detections.last,
              detections.count >= 2 else { return nil }

        let totalFrames = last.frameIndex - first.frameIndex
        let totalTime = last.timestamp - first.timestamp

        guard totalTime > 0 else { return nil }
        return Double(totalFrames) / totalTime
    }
}
