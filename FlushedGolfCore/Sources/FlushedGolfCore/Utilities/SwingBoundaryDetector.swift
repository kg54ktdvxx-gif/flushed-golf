// MARK: - SwingBoundaryDetector.swift

// FlushedGolfCore
//
// Detects swing boundaries (takeaway, top, impact) directly from club head
// positions. No pose data, no velocity heuristics, no V-pattern scoring.
//
// The club head trajectory IS the swing. Address → backswing (extreme position)
// → impact (returns to address). That's the entire algorithm.

import CoreGraphics
import Foundation

public enum SwingBoundaryDetector {
    // MARK: - Types

    public struct Boundaries: Sendable, Equatable {
        public let takeawayFrame: Int
        public let topFrame: Int
        public let impactFrame: Int
    }

    // MARK: - Detection

    /// Detect swing boundaries from club head positions.
    ///
    /// Algorithm:
    /// 1. Address position = average of first N stationary frames
    /// 2. Top of backswing = most extreme club head position (min X for DTL, min Y for face-on)
    ///    in the first 80% of frames (tail guard prevents post-swing finish selection)
    /// 3. Impact = first frame after top where club head returns near address position
    /// 4. Takeaway = last frame before top where club head was still near address
    ///
    /// - Parameters:
    ///   - positions: Club head positions sorted by frame index, in normalized [0,1] display space
    ///   - isDTL: Whether the camera view is down-the-line (affects which axis defines "top")
    ///   - frameRate: Video frame rate (used to estimate impact timing when position-based detection fails)
    /// - Returns: Detected boundaries, or nil if insufficient data
    public static func detect(
        positions: [(frameIndex: Int, position: CGPoint)],
        isDTL: Bool,
        frameRate: Double = 60.0
    ) -> Boundaries? {
        guard positions.count >= 10 else { return nil }

        let sorted = positions.sorted { $0.frameIndex < $1.frameIndex }

        // 1. Determine address position from early stationary frames.
        //    Average the first 5 positions — the golfer is standing at address.
        let addressCount = min(5, sorted.count)
        let addressX = sorted.prefix(addressCount).map(\.position.x).reduce(0, +) / CGFloat(addressCount)
        let addressY = sorted.prefix(addressCount).map(\.position.y).reduce(0, +) / CGFloat(addressCount)
        let addressPos = CGPoint(x: addressX, y: addressY)

        // 2. Find top of backswing — most extreme position in first 80% of frames.
        //    The 80% tail guard prevents selecting post-swing finish positions.
        let tailGuardCount = max(10, Int(Double(sorted.count) * 0.80))
        let safePositions = Array(sorted.prefix(tailGuardCount))

        let topEntry: (frameIndex: Int, position: CGPoint)?
        if isDTL {
            // DTL: club extends leftward at top → minimum X
            topEntry = safePositions.min(by: { $0.position.x < $1.position.x })
        } else {
            // Face-on: club goes highest at top → minimum Y
            topEntry = safePositions.min(by: { $0.position.y < $1.position.y })
        }

        guard let top = topEntry else { return nil }

        // Sanity check: top should be significantly different from address
        let topDist = hypot(top.position.x - addressPos.x, top.position.y - addressPos.y)
        guard topDist > 0.10 else { return nil } // No swing detected

        // 3. Find impact — first frame after top where club returns near address.
        //    When positions between top and finish are Kalman-interpolated (straight line),
        //    no frame will pass near address. Fall back to timing: downswing ≈ 0.3s
        //    (biomechanical constant, 0.25-0.35s for all skill levels).
        let postTop = sorted.filter { $0.frameIndex > top.frameIndex }

        let impactFrame: Int
        let returnThreshold: CGFloat = 0.15 // Normalized distance to address

        if let nearAddress = postTop.first(where: {
            hypot($0.position.x - addressPos.x, $0.position.y - addressPos.y) < returnThreshold
        }) {
            impactFrame = nearAddress.frameIndex
        } else {
            // No frame returns near address — Kalman interpolated a straight line
            // through the downswing gap. Estimate impact from timing.
            let downswingFrames = Int(0.3 * frameRate) // ~18 frames at 60fps
            let estimatedImpact = top.frameIndex + downswingFrames
            // Use the closest actual frame to the estimate
            if let nearestFrame = postTop.min(by: {
                abs($0.frameIndex - estimatedImpact) < abs($1.frameIndex - estimatedImpact)
            }) {
                impactFrame = nearestFrame.frameIndex
            } else {
                return nil
            }
        }

        // 4. Find takeaway — last frame before top still near address.
        let preTop = sorted.filter { $0.frameIndex < top.frameIndex }
        let addressThreshold: CGFloat = 0.04 // Tight threshold — at address, club barely moves

        let takeawayFrame: Int
        if let lastStationary = preTop.last(where: {
            hypot($0.position.x - addressPos.x, $0.position.y - addressPos.y) < addressThreshold
        }) {
            takeawayFrame = lastStationary.frameIndex
        } else {
            // All pre-top frames show movement — takeaway is the earliest frame
            takeawayFrame = sorted.first?.frameIndex ?? 0
        }

        return Boundaries(
            takeawayFrame: takeawayFrame,
            topFrame: top.frameIndex,
            impactFrame: impactFrame
        )
    }
}
