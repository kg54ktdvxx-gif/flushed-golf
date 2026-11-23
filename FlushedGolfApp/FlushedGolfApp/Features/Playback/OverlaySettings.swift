import CoreGraphics
import FlushedGolfCore
import Foundation

/// The review screen's overlay switches, each kept in UserPreferences as it changes.
///
/// Until 17 Nov 2026 this also held analysis modes (Full, Posture, Swing, Ball, Clean) that
/// nothing could select, and switches for the ball, ball flight, shot tracer, a debug skeleton
/// and the voice coach, none of which had a control or, without the ball model, any data.
@MainActor
@Observable
final class OverlaySettings {
    // MARK: - Overlay switches

    var showSkeleton: Bool = true {
        didSet { UserPreferences.shared.showSkeleton = showSkeleton }
    }

    var showClubTrail: Bool = true {
        didSet { UserPreferences.shared.showClubTrail = showClubTrail }
    }

    var showSwingPlane: Bool = false {
        didSet { UserPreferences.shared.showSwingPlane = showSwingPlane }
    }

    var showSpineAngle: Bool = false {
        didSet { UserPreferences.shared.showSpineAngle = showSpineAngle }
    }

    /// Developer setting: draw the raw Pass 1 club detections instead of the processed trail.
    /// Read once when the player opens; Settings → Developer → Raw Club Trail changes it.
    var showRawClubTrail: Bool = UserPreferences.shared.showRawClubTrail {
        didSet { UserPreferences.shared.showRawClubTrail = showRawClubTrail }
    }

    // MARK: - Init

    init() {
        let prefs = UserPreferences.shared
        self.showSkeleton = prefs.showSkeleton
        self.showClubTrail = prefs.showClubTrail
        self.showSwingPlane = prefs.showSwingPlane
        self.showSpineAngle = prefs.showSpineAngle
    }
}
