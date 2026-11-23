// MARK: - VisionClubTracker.swift

// Apple Vision framework object tracking for smooth club head trails
//
// Uses VNTrackObjectRequest to track club head between YOLO detections.
// This fills gaps where YOLO loses the club due to motion blur.

import CoreGraphics
import CoreVideo
import Foundation
import os
import Vision

// MARK: - VisionClubTracker

/// Tracks club head using Apple Vision's object tracking API
///
/// Strategy:
/// 1. Initialize tracking from YOLO bounding box detection
/// 2. Track frame-to-frame using VNTrackObjectRequest (fast, native)
/// 3. Re-initialize when confidence drops or YOLO provides new detection
///
/// This is much faster than running YOLO every frame and provides
/// smooth interpolation through motion blur.
///
/// # Thread Safety
/// Mutable state is guarded by an `OSAllocatedUnfairLock`. The 50–200 ms
/// `VNSequenceRequestHandler.perform(...)` call inside `track(...)` runs
/// OUTSIDE the lock — callers reading `currentPosition` etc. while
/// tracking is in flight will not block on Vision.
///
/// A monotonic `generation` counter, bumped by `initializeTracking()` and
/// `reset()`, is captured under the lock before `perform()` and re-checked
/// before write-back. If the generation changed, the result is discarded
/// rather than clobbering the new tracking session — so concurrent
/// `track(...)` / `initializeTracking(...)` are race-safe at the cost of
/// the in-flight track's result.
@available(iOS 18, macOS 15, *)
public final class VisionClubTracker: @unchecked Sendable {
    // MARK: - Synchronization

    /// Lock protecting all mutable state. `@unchecked Sendable` is required
    /// because `VNSequenceRequestHandler` is non-Sendable and cannot live
    /// inside `OSAllocatedUnfairLock<State: Sendable>`.
    private let lock = OSAllocatedUnfairLock()

    // MARK: - Configuration

    /// Minimum confidence to continue tracking (0-1)
    /// Below this, request new YOLO detection
    public var minimumConfidence: Float {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _minimumConfidence
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _minimumConfidence = newValue
        }
    }

    private var _minimumConfidence: Float = 0.3

    /// Tracking level: .fast or .accurate
    /// .accurate is better for fast-moving objects like club heads
    public var trackingLevel: VNRequestTrackingLevel {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _trackingLevel
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _trackingLevel = newValue
        }
    }

    private var _trackingLevel: VNRequestTrackingLevel = .accurate

    // MARK: - State (all access must be synchronized)

    private var lastObservation: VNDetectedObjectObservation?
    private var sequenceHandler: VNSequenceRequestHandler
    private var isTracking: Bool = false

    /// Bumped whenever `initializeTracking()` or `reset()` invalidates the
    /// current tracking session. `track(...)` snapshots this under the lock,
    /// runs `Vision.perform()` outside the lock, then discards the result if
    /// the generation changed in the meantime.
    private var generation: UInt64 = 0
    private var _needsRedetection: Bool = false
    private var _currentPosition: CGPoint?
    private var _currentConfidence: Float = 0
    private var _currentBoundingBox: CGRect?

    /// Set to true when tracking confidence drops below threshold
    public private(set) var needsRedetection: Bool {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _needsRedetection
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _needsRedetection = newValue
        }
    }

    /// Current tracked position (normalized 0-1 coordinates)
    public private(set) var currentPosition: CGPoint? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _currentPosition
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _currentPosition = newValue
        }
    }

    /// Current tracking confidence (0-1)
    public private(set) var currentConfidence: Float {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _currentConfidence
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _currentConfidence = newValue
        }
    }

    /// Current tracked bounding box (normalized 0-1 coordinates)
    public private(set) var currentBoundingBox: CGRect? {
        get {
            lock.lock()
            defer { lock.unlock() }
            return _currentBoundingBox
        }
        set {
            lock.lock()
            defer { lock.unlock() }
            _currentBoundingBox = newValue
        }
    }

    // MARK: - Initialization

    public init() {
        self.sequenceHandler = VNSequenceRequestHandler()
    }

    // MARK: - Public Methods

    /// Initialize tracking from a YOLO detection
    ///
    /// Call this when YOLO successfully detects the club head.
    /// Vision tracking will then track frame-to-frame until confidence drops.
    ///
    /// - Parameters:
    ///   - boundingBox: Bounding box in normalized coordinates (0-1, bottom-left origin)
    ///   - confidence: Detection confidence from YOLO
    public func initializeTracking(from boundingBox: CGRect, confidence: Float) {
        lock.lock()
        defer { lock.unlock() }

        // Create observation from bounding box
        // Note: Vision uses bottom-left origin. Caller must Y-flip from top-left if needed.
        let observation = VNDetectedObjectObservation(boundingBox: boundingBox)

        lastObservation = observation
        isTracking = true
        _needsRedetection = false
        _currentConfidence = confidence
        _currentBoundingBox = boundingBox
        _currentPosition = CGPoint(x: boundingBox.midX, y: boundingBox.midY)

        // Reset sequence handler for new tracking session
        sequenceHandler = VNSequenceRequestHandler()
        generation &+= 1
    }

    /// Track the object in a new frame
    ///
    /// Call this for each frame after initialization.
    /// Returns the tracked position, or nil if tracking failed.
    ///
    /// - Parameters:
    ///   - pixelBuffer: The video frame to track in
    ///   - orientation: Image orientation for proper coordinate transformation
    /// - Returns: Tracked center position in normalized coordinates, or nil
    public func track(
        in pixelBuffer: CVPixelBuffer,
        orientation: CGImagePropertyOrientation = .up
    ) -> CGPoint? {
        lock.lock()
        guard isTracking, let observation = lastObservation else {
            lock.unlock()
            return nil
        }
        let request = VNTrackObjectRequest(detectedObjectObservation: observation)
        request.trackingLevel = _trackingLevel
        let minConfidence = _minimumConfidence
        let handler = sequenceHandler
        let snapshotGen = generation
        lock.unlock()

        // Vision.perform() runs OUTSIDE the lock (50–200 ms).
        let result: VNDetectedObjectObservation?
        do {
            try handler.perform([request], on: pixelBuffer, orientation: orientation)
            result = request.results?.first as? VNDetectedObjectObservation
        } catch {
            lock.lock()
            if generation == snapshotGen { handleTrackingLostLocked() }
            lock.unlock()
            return nil
        }

        lock.lock()
        defer { lock.unlock() }
        // Discard if initializeTracking()/reset() ran during perform().
        guard generation == snapshotGen else { return nil }
        guard let result else {
            handleTrackingLostLocked()
            return nil
        }
        lastObservation = result
        _currentConfidence = result.confidence
        _currentBoundingBox = result.boundingBox
        _currentPosition = CGPoint(x: result.boundingBox.midX, y: result.boundingBox.midY)
        if result.confidence < minConfidence {
            _needsRedetection = true
        }
        return _currentPosition
    }

    /// Track using CGImage (for compatibility)
    ///
    /// - Parameters:
    ///   - image: The video frame as CGImage
    ///   - orientation: Image orientation
    /// - Returns: Tracked center position in normalized coordinates, or nil
    public func track(
        in image: CGImage,
        orientation: CGImagePropertyOrientation = .up
    ) -> CGPoint? {
        lock.lock()
        guard isTracking, let observation = lastObservation else {
            lock.unlock()
            return nil
        }
        let request = VNTrackObjectRequest(detectedObjectObservation: observation)
        request.trackingLevel = _trackingLevel
        let minConfidence = _minimumConfidence
        let handler = sequenceHandler
        let snapshotGen = generation
        lock.unlock()

        let result: VNDetectedObjectObservation?
        do {
            try handler.perform([request], on: image, orientation: orientation)
            result = request.results?.first as? VNDetectedObjectObservation
        } catch {
            lock.lock()
            if generation == snapshotGen { handleTrackingLostLocked() }
            lock.unlock()
            return nil
        }

        lock.lock()
        defer { lock.unlock() }
        guard generation == snapshotGen else { return nil }
        guard let result else {
            handleTrackingLostLocked()
            return nil
        }
        lastObservation = result
        _currentConfidence = result.confidence
        _currentBoundingBox = result.boundingBox
        _currentPosition = CGPoint(x: result.boundingBox.midX, y: result.boundingBox.midY)
        if result.confidence < minConfidence {
            _needsRedetection = true
        }
        return _currentPosition
    }

    /// Update tracking with a new YOLO detection
    ///
    /// Call this when YOLO provides a new detection to correct drift
    /// and reset confidence.
    ///
    /// - Parameters:
    ///   - boundingBox: New bounding box from YOLO
    ///   - confidence: Detection confidence
    public func updateWithDetection(_ boundingBox: CGRect, confidence: Float) {
        initializeTracking(from: boundingBox, confidence: confidence)
    }

    /// Stop tracking
    public func stopTracking() {
        lock.lock()
        defer { lock.unlock() }

        isTracking = false
        lastObservation = nil
        _currentPosition = nil
        _currentBoundingBox = nil
        _currentConfidence = 0
        _needsRedetection = false
    }

    /// Reset the tracker for a new video
    public func reset() {
        lock.lock()
        defer { lock.unlock() }

        isTracking = false
        lastObservation = nil
        _currentPosition = nil
        _currentBoundingBox = nil
        _currentConfidence = 0
        _needsRedetection = false
        sequenceHandler = VNSequenceRequestHandler()
        generation &+= 1
    }

    // MARK: - Private Methods

    /// Handle tracking lost - must be called while holding lock
    private func handleTrackingLostLocked() {
        isTracking = false
        _needsRedetection = true
        _currentConfidence = 0
    }
}

// MARK: - VisionTrackingResult

/// Result from Vision tracking
public struct VisionTrackingResult: Sendable {
    /// Center position in normalized coordinates (0-1)
    public let position: CGPoint

    /// Bounding box in normalized coordinates
    public let boundingBox: CGRect

    /// Tracking confidence (0-1)
    public let confidence: Float

    /// Whether re-detection is recommended
    public let needsRedetection: Bool
}

// MARK: - Extension for batch processing

@available(iOS 18, macOS 15, *)
extension VisionClubTracker {
    /// Process multiple frames and return tracking results
    ///
    /// Useful for offline video analysis where you have all frames available.
    ///
    /// - Parameters:
    ///   - frames: Array of pixel buffers
    ///   - initialBoundingBox: Starting bounding box from YOLO
    ///   - initialConfidence: Starting confidence
    /// - Returns: Array of tracking results, one per frame
    public func trackSequence(
        frames: [CVPixelBuffer],
        initialBoundingBox: CGRect,
        initialConfidence: Float
    ) -> [VisionTrackingResult?] {
        guard !frames.isEmpty else { return [] }

        var results: [VisionTrackingResult?] = []

        // Initialize with first detection
        initializeTracking(from: initialBoundingBox, confidence: initialConfidence)

        // First frame uses initialization position
        results.append(VisionTrackingResult(
            position: CGPoint(x: initialBoundingBox.midX, y: initialBoundingBox.midY),
            boundingBox: initialBoundingBox,
            confidence: initialConfidence,
            needsRedetection: false
        ))

        // Track through remaining frames
        for frame in frames.dropFirst() {
            if let position = track(in: frame) {
                results.append(VisionTrackingResult(
                    position: position,
                    boundingBox: currentBoundingBox ?? .zero,
                    confidence: currentConfidence,
                    needsRedetection: needsRedetection
                ))
            } else {
                results.append(nil)
            }
        }

        return results
    }
}
