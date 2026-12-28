// MARK: - SwingScorecard.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// One row of numbers per clip that says whether the club path is usable, measured over the swing
// itself (takeaway to just after impact) and not over the whole clip.
//
// Detection rate over a clip has misled this project twice: it counts the minutes of standing at
// address, and it counts a confidently wrong point as a success. The scorecard instead asks where
// the swing is, how much of it has a measured head, and how long the path goes blind. It is computed
// from saved club-trail inputs, so a change to the gate, the fill or the swing finder is scored on
// the whole swing set in milliseconds.

import CoreGraphics
import Foundation

// MARK: - SwingScorecard

public struct SwingScorecard: Sendable {
    public struct Row: Sendable {
        /// The swing the path would be drawn for; nil when no full swing was found
        public let swing: SwingFinder.Swing?
        /// Every full swing found in the clip
        public let swingCount: Int
        /// Frames from takeaway to `tail` after impact
        public let frames: Int
        /// Of those, frames whose head was measured and kept by the gate
        public let measured: Int
        /// Of those, frames given a filled-in point
        public let filled: Int
        /// Of those, frames where the detector saw a head that the gate or confidence floor removed
        public let removed: Int
        /// Longest run of frames with no measured head
        public let longestGapFrames: Int
        public let longestGapSeconds: TimeInterval
        /// Longest run of frames with no point at all, measured or filled: where the drawn path
        /// would break
        public let longestBlindFrames: Int
        /// Detections removed inside the swing, by reason: the gate's reasons, and "offCurve" for
        /// the ones `StrayPointFinder` dropped
        public let removedByReason: [String: Int]

        /// Share of the swing's frames with a measured, kept head
        public var coverage: Double { frames > 0 ? Double(measured) / Double(frames) : 0 }
    }

    /// How long after impact the swing still counts, seconds
    public var tail: TimeInterval = 0.3
    public var finder = SwingFinder()

    public init() {}

    /// - Parameter aspect: Width / height of the displayed video.
    public func score(_ inputs: ClubTrailInputs, aspect: CGFloat) -> Row {
        // The swing is found from the raw heads above the confidence floor, before the gate, so a
        // gate that removes too much cannot hide the swing from the scorecard
        let samples = SwingFinder.samples(
            from: inputs.observations, minConfidence: inputs.minConfidence, within: inputs.denseWindows
        )
        let swings = finder.findSwings(in: samples, aspect: aspect, golferHeight: inputs.golferHeight, hands: inputs.handsPath ?? [])
        guard let swing = swings.last else {
            return Row(
                swing: nil, swingCount: 0, frames: 0, measured: 0, filled: 0, removed: 0,
                longestGapFrames: 0, longestGapSeconds: 0, longestBlindFrames: 0, removedByReason: [:]
            )
        }

        let processor = ClubTrailPostProcessor(
            configuration: .standard(
                minConfidence: inputs.minConfidence, aspect: aspect, golferHeight: inputs.golferHeight,
                swing: (inputs.observations, swing), faceOn: !inputs.isDTL, strikeHeardAt: inputs.strikeSound?.impact
            ),
            handedness: inputs.handedness
        )
        let trail = processor.process(
            inputs.observations, targets: inputs.targets, frameRate: inputs.frameRate, joining: inputs.joinedStretches ?? []
        )

        let start = swing.takeaway.time
        let end = swing.impact.time + tail
        var timeByFrame: [Int: TimeInterval] = [:]
        for observation in inputs.observations { timeByFrame[observation.frameIndex] = observation.timestamp }
        for target in inputs.targets { timeByFrame[target.frameIndex] = target.timestamp }
        let window = timeByFrame.filter { $0.value >= start && $0.value <= end }.keys.sorted()
        let windowSet = Set(window)

        let measuredFrames = Set(trail.points.filter(\.isMeasured).map(\.frameIndex)).intersection(windowSet)
        let filledFrames = Set(trail.points.filter { !$0.isMeasured }.map(\.frameIndex)).intersection(windowSet)
        let observedFrames = Set(inputs.observations.map(\.frameIndex)).intersection(windowSet)

        var longest: (frames: Int, seconds: TimeInterval) = (0, 0)
        var gapStart: Int?
        var gapLength = 0
        func closeGap(before frame: Int?) {
            guard let first = gapStart, gapLength > longest.frames else { return }
            let startTime = timeByFrame[first] ?? 0
            let endTime = frame.flatMap { timeByFrame[$0] } ?? end
            longest = (gapLength, endTime - startTime)
        }
        for frame in window {
            if measuredFrames.contains(frame) {
                closeGap(before: frame)
                gapStart = nil
                gapLength = 0
            } else {
                if gapStart == nil { gapStart = frame }
                gapLength += 1
            }
        }
        closeGap(before: nil)

        var longestBlind = 0
        var blind = 0
        for frame in window {
            blind = measuredFrames.contains(frame) || filledFrames.contains(frame) ? 0 : blind + 1
            longestBlind = max(longestBlind, blind)
        }

        var reasons = Dictionary(
            grouping: trail.rejected.filter { windowSet.contains($0.frameIndex) },
            by: { $0.reason.kind }
        ).mapValues(\.count)
        let strays = trail.strayFrames.count(where: { windowSet.contains($0) })
        if strays > 0 { reasons["offCurve"] = strays }
        let beyondReach = trail.beyondReachFrames.count(where: { windowSet.contains($0) })
        if beyondReach > 0 { reasons["beyondReach"] = beyondReach }

        return Row(
            swing: swing,
            swingCount: swings.count,
            frames: window.count,
            measured: measuredFrames.count,
            filled: filledFrames.count,
            removed: observedFrames.subtracting(measuredFrames).count,
            longestGapFrames: longest.frames,
            longestGapSeconds: longest.seconds,
            longestBlindFrames: longestBlind,
            removedByReason: reasons
        )
    }
}
