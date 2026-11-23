// MARK: - SmashFactorTable.swift

// FlushedGolfCore
//
// Typical smash factor (ball speed / club speed) values per club type.
// Based on TrackMan and Foresight launch monitor data aggregated from
// tour averages and amateur norms.
//
// Used to derive ball speed from measured club head speed when direct
// ball speed measurement is unavailable (no launch monitor, 2D video only).

import Foundation

// MARK: - SmashFactorTable

/// Lookup table for typical smash factors by club type.
///
/// Smash factor = ball speed / club head speed. Values are well-established
/// from launch monitor data (TrackMan, Foresight). Higher loft = lower smash
/// factor because more energy goes into spin rather than ball velocity.
///
/// These are mid-range values suitable for average golfers. Tour pros may
/// reach the upper end (driver 1.50), while beginners may be 0.05 lower.
public enum SmashFactorTable {
    /// Typical smash factor for a given club type.
    public static func typical(for clubType: ClubType) -> Float {
        switch clubType {
        case .driver:
            return 1.48
        case .wood3, .wood5:
            return 1.45
        case .hybrid:
            return 1.40
        case .iron3:
            return 1.37
        case .iron4, .iron5:
            return 1.35
        case .iron6, .iron7:
            return 1.30
        case .iron8, .iron9:
            return 1.27
        case .pitchingWedge:
            return 1.24
        case .gapWedge:
            return 1.20
        case .sandWedge:
            return 1.16
        case .lobWedge:
            return 1.12
        case .putter:
            return 1.05
        case .unknown:
            return 1.35
        }
    }

    /// Plausible range for a given club type (for validation).
    public static func plausibleRange(for clubType: ClubType) -> ClosedRange<Float> {
        switch clubType {
        case .driver:
            return 1.40...1.52
        case .wood3, .wood5, .hybrid:
            return 1.35...1.50
        case .iron3, .iron4, .iron5:
            return 1.28...1.42
        case .iron6, .iron7, .iron8, .iron9:
            return 1.20...1.38
        case .pitchingWedge, .gapWedge:
            return 1.15...1.30
        case .sandWedge, .lobWedge:
            return 1.05...1.25
        case .putter:
            return 0.95...1.10
        case .unknown:
            return 1.10...1.50
        }
    }
}
