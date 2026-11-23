// MARK: - MotionBlurService.swift

// FlushedGolfCore
//
// Protocol for applying ML-based motion blur to video frames during export.
// Provides cinematic slow-shutter-speed effect for social media sharing.

import CoreVideo
import Foundation

// MARK: - MotionBlurService

/// Applies ML-based motion blur to video frames for cinematic export.
///
/// Uses VTFrameProcessor's motion blur effect to simulate slow-shutter blur,
/// giving exported swing videos a professional, broadcast-quality look.
///
/// **Usage:**
/// 1. Call ``prepare(width:height:)`` once before processing
/// 2. Call ``applyBlur(...)`` per frame triplet (previous, current, next)
/// 3. Call ``teardown()`` when done
public protocol MotionBlurService: Sendable {
    func prepare(width: Int, height: Int) async throws

    /// Apply motion blur to a frame using adjacent frames for motion estimation.
    ///
    /// - Parameters:
    ///   - previous: Previous frame (nil for first frame)
    ///   - current: The frame to blur
    ///   - next: Next frame (nil for last frame)
    ///   - strength: Blur strength 1-100 (higher = more blur)
    /// - Returns: Blurred pixel buffer
    func applyBlur(
        previous: CVPixelBuffer?,
        current: CVPixelBuffer,
        next: CVPixelBuffer?,
        strength: Int
    ) async throws -> CVPixelBuffer

    func teardown()

    static var isSupported: Bool { get }
}

// MARK: - Factory Extensions

#if !targetEnvironment(simulator)
@available(macOS 15.4, iOS 26.0, *)
public extension MotionBlurService where Self == VTMotionBlurService {
    static var vt: VTMotionBlurService { .init() }
}
#endif
