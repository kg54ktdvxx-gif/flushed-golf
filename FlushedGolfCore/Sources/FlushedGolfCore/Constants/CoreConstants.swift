// MARK: - CoreConstants.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Centralized constants for the FlushedGolfCore framework.
// Organized by service/feature area for easy maintenance.

import CoreGraphics
import Foundation

// MARK: - CoreConstants

/// Centralized constants for FlushedGolfCore framework.
///
/// # Organization
/// Constants are grouped by service/feature area:
/// - `Video`: Frame rates and video processing
/// - `Physics`: Physical constants and conversions
/// - `KalmanFilters`: Tracking filter parameters
///
/// The other sections (club tracking, pose, audio impact, biomechanics, hand signals and more) were
/// never read by the code they described and were removed in stage 8 of
/// Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026).
///
/// # Usage
/// ```swift
/// let fps = CoreConstants.Video.defaultFrameRate  // 240
/// let gravity = CoreConstants.Physics.gravity     // 9.81
/// ```
public enum CoreConstants {
    // MARK: - Video & Frame Rate

    /// Video processing constants
    public enum Video {
        /// Default high-speed video frame rate (240 fps for slow-motion golf)
        public static let defaultFrameRate: Float = 240

        /// Fallback frame rate when actual rate unknown
        public static let fallbackFrameRate: Float = 60

        /// Minimum supported frame rate
        public static let minFrameRate: Float = 30

        /// Standard video frame rate
        public static let standardFrameRate: Float = 30

        /// High-speed video frame rate (120 fps)
        public static let highSpeedFrameRate: Float = 120
    }

    // MARK: - Physics

    /// Physical constants and unit conversions
    public enum Physics {
        /// Standard gravity acceleration (m/s²)
        public static let gravity: Float = 9.81

        /// Meters per second to miles per hour conversion factor
        public static let mpsToMph: Float = 2.23694

        /// Meters per second to kilometers per hour conversion factor
        public static let mpsToKph: Float = 3.6

        /// Golf ball diameter in meters (42.67mm / 1.68 inches)
        public static let golfBallDiameterMeters: Double = 0.04267

        /// Golf ball radius in meters
        public static let golfBallRadiusMeters: Double = 0.021335

        /// Default camera vertical field of view in meters (for ball tracking)
        public static let defaultCameraVerticalFOVMeters: Float = 6.0
    }

    // MARK: - Kalman Filters

    /// Kalman filter parameters for trajectory tracking
    public enum KalmanFilters {
        /// Ball tracking filter parameters
        public enum Ball {
            /// Process noise scale (lower = smoother, less responsive)
            public static let processNoise: Float = 0.001

            /// Base measurement noise (higher = trust measurements less)
            public static let measurementNoise: Float = 0.005

            /// Velocity blending alpha (weight for predicted velocity)
            public static let velocityBlendAlpha: Float = 0.7

            /// Velocity blending beta (weight for measured velocity)
            public static let velocityBlendBeta: Float = 0.3

            /// Minimum confidence floor for calculations
            public static let confidenceFloor: Float = 0.1

            /// Velocity uncertainty scaling factor
            public static let velocityUncertaintyScale: Float = 10.0

            /// Initial position uncertainty
            public static let initialPositionUncertainty: Float = 1.0
        }

        /// Club tracking filter parameters (higher noise for faster movement)
        public enum Club {
            /// Process noise scale (higher than ball for faster movement)
            public static let processNoise: Float = 0.1

            /// Base measurement noise
            public static let measurementNoise: Float = 0.008

            /// Maximum frames to predict without detection
            /// Increased from 5 to 15 to handle longer gaps during fast downswing motion
            /// At 30fps, this is 0.5 seconds; at 240fps, ~0.06 seconds
            public static let maxPredictionFrames: Int = 15

            /// Velocity blending alpha (weight for predicted velocity)
            public static let velocityBlendAlpha: Float = 0.6

            /// Velocity blending beta (weight for measured velocity)
            public static let velocityBlendBeta: Float = 0.4

            /// Acceleration blending alpha
            public static let accelerationBlendAlpha: Float = 0.5

            /// Acceleration blending beta
            public static let accelerationBlendBeta: Float = 0.5

            /// Velocity uncertainty scaling factor
            public static let velocityUncertaintyScale: Float = 10.0

            /// Acceleration uncertainty scaling factor
            public static let accelerationUncertaintyScale: Float = 50.0

            /// Minimum confidence floor for calculations
            public static let confidenceFloor: Float = 0.1
        }
    }
}
