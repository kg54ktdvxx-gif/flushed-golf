import FlushedGolfCore
import SwiftUI

/// Defines the color palettes and gradient logic for the playback overlays.
/// Focuses on high-contrast "Neon" aesthetics for visibility against video.
enum TrailColorScheme {
    // MARK: - Velocity Gradients

    /// Returns a gradient representing speed.
    /// - Parameter speed: Speed in m/s (approx range 0-50).
    /// - Returns: A gradient from Cool/Slow to Hot/Fast.
    static func velocityGradient(for speed: Double) -> LinearGradient {
        // Simple mapping:
        // Low speed (< 10 m/s) -> Blue/Cyan
        // Med speed (10-30 m/s) -> Green/Yellow
        // High speed (> 30 m/s) -> Orange/Red/Magenta

        // For a single point, we often want a specific color, but for a whole trail,
        // we might want a gradient along the stroke.
        // This function returns a generic "speed" gradient for UI elements.

        if speed < 10 {
            LinearGradient(
                colors: [Color(hex: 0x06B6D4), Color(hex: 0x3B82F6)], // Cyan -> Blue
                startPoint: .leading,
                endPoint: .trailing
            )
        } else if speed < 30 {
            LinearGradient(
                colors: [Color(hex: 0x13EC5B), Color(hex: 0xEAB308)], // Green -> Yellow
                startPoint: .leading,
                endPoint: .trailing
            )
        } else {
            LinearGradient(
                colors: [Color(hex: 0xF97316), Color(hex: 0xEF4444), Color(hex: 0xEC022C)], // Orange -> Red -> Magenta
                startPoint: .leading,
                endPoint: .trailing
            )
        }
    }

    /// Returns a single specific color for a velocity value.
    static func velocityColor(for speed: Double) -> Color {
        // Interpolation could be smoother, but using steps for clear distinction
        if speed < 5 { return Color(hex: 0x3B82F6) } // Blue (Slow)
        if speed < 15 { return Color(hex: 0x06B6D4) } // Cyan
        if speed < 25 { return Color(hex: 0x13EC5B) } // Green
        if speed < 35 { return Color(hex: 0xEAB308) } // Yellow
        if speed < 45 { return Color(hex: 0xF97316) } // Orange
        return Color(hex: 0xEF4444) // Red (Fast)
    }

    // MARK: - Relative Speed (club path)

    /// Speed of each trail point relative to the swing's fastest stretch, 0…1. Measured in video space
    /// (x scaled by the width/height aspect), smoothed over five points, and divided by the 95th
    /// percentile so one jittery detection does not wash out the rest of the swing.
    ///
    /// - Parameter afterGap: for each point, whether the club head went unseen between the point
    ///   before and it (`TrailPoint.afterGap`). How far it went in that time is not known, so
    ///   such a point takes the speed of the stretch it begins. Empty: no gaps.
    static func relativeSpeeds(points: [CGPoint], frames: [Int], fps: Double, aspect: CGFloat, afterGap: [Bool] = []) -> [Double] {
        guard fps > 0 else { return Array(repeating: 0, count: points.count) }
        return relativeSpeeds(points: points, times: frames.map { Double($0) / fps }, aspect: aspect, afterGap: afterGap)
    }

    /// The same from each point's real time, for clips whose frames are not evenly spaced.
    static func relativeSpeeds(points: [CGPoint], times: [TimeInterval], aspect: CGFloat, afterGap: [Bool] = []) -> [Double] {
        let count = points.count
        guard count >= 2, times.count == count else { return Array(repeating: 0, count: count) }
        var raw = [Double](repeating: 0, count: count)
        var acrossAGap: [Int] = []
        for index in 1 ..< count {
            if index < afterGap.count, afterGap[index] {
                acrossAGap.append(index)
                continue
            }
            let dt = times[index] - times[index - 1]
            guard dt > 0 else {
                raw[index] = raw[index - 1]
                continue
            }
            let dx = Double((points[index].x - points[index - 1].x) * aspect)
            let dy = Double(points[index].y - points[index - 1].y)
            raw[index] = (dx * dx + dy * dy).squareRoot() / dt
        }
        // Last first, so a point alone between two gaps takes the speed of the stretch after it
        for index in acrossAGap.reversed() { raw[index] = index + 1 < count ? raw[index + 1] : raw[index - 1] }
        raw[0] = raw[1]
        let smoothed = (0 ..< count).map { index in
            let window = raw[max(0, index - 2) ... min(count - 1, index + 2)]
            return window.reduce(0, +) / Double(window.count)
        }
        let sorted = smoothed.sorted()
        let reference = sorted[Int((Double(sorted.count - 1) * 0.95).rounded(.down))]
        guard reference > 0 else { return Array(repeating: 0, count: count) }
        return smoothed.map { min($0 / reference, 1) }
    }

    /// Eleven steps from slow (blue) through yellow to fast (orange): the club path colour for a
    /// relative speed. Stepped so the renderer can join neighbouring segments of one colour into a path.
    private static let speedSteps: [Color] = (0 ... 10).map { step in
        let t = Double(step) / 10
        let slow = (r: 100.0, g: 181.0, b: 246.0)
        let mid = (r: 255.0, g: 224.0, b: 130.0)
        let fast = (r: 255.0, g: 138.0, b: 61.0)
        let (a, b, u) = t <= 0.55 ? (slow, mid, t / 0.55) : (mid, fast, (t - 0.55) / 0.45)
        return Color(
            .sRGB,
            red: (a.r + (b.r - a.r) * u) / 255,
            green: (a.g + (b.g - a.g) * u) / 255,
            blue: (a.b + (b.b - a.b) * u) / 255
        )
    }

    static func relativeSpeedColor(_ fraction: Double) -> Color {
        let clamped = fraction.isFinite ? min(max(fraction, 0), 1) : 0
        return speedSteps[Int((clamped * 10).rounded())]
    }

    // MARK: - Phase Colors (Neon)

    /// Returns a neon color corresponding to the swing phase.
    static func phaseColor(for phase: SwingPhase) -> Color {
        switch phase {
        case .background: Color(hex: 0x808080) // Gray (no swing)
        case .address: Color(hex: 0x00F0FF) // Neon Cyan
        case .toeUp: Color(hex: 0xBD00FF) // Neon Purple
        case .midBackswing: Color(hex: 0x7000FF) // Deep Neon Purple
        case .top: Color(hex: 0xFF00FF) // Magenta
        case .midDownswing: Color(hex: 0xFFD600) // Neon Yellow
        case .impact: Color(hex: 0xFF0000) // Neon Red
        case .followThrough: Color(hex: 0x00FF9D) // Neon Green
        case .finish: Color(hex: 0x00C2FF) // Brighter Blue
        }
    }

    // MARK: - Object Colors

    /// Neon yellow for ball tracking constraints/boxes.
    static let ballConstraintColor = Color(hex: 0xF7FF00)

    /// Bright white for the ball trajectory core.
    static let trajectoryCore = Color.white

    /// Neon orange for the ball trajectory glow.
    static let trajectoryGlow = Color(hex: 0xFF5C00)
}
