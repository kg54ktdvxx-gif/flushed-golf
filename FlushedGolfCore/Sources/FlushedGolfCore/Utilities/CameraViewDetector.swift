// MARK: - CameraViewDetector.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Detects camera view angle (DTL vs Face-On) from skeleton pose analysis

import Foundation
import simd

// MARK: - DetectedCameraView

/// Detected camera view type for golf swing videos
public enum DetectedCameraView: String, Codable, Sendable {
    case downTheLine = "dtl" // Camera behind golfer looking at target
    case faceOn = "face_on" // Camera perpendicular to target line
    case unknown // Could not determine

    /// Whether the swing plane should flip X direction
    ///
    /// Standard DTL view for right-handed golfer:
    /// - Camera positioned behind and to the golfer's right
    /// - Target line goes from RIGHT to LEFT on screen
    /// - Swing plane extends UP and to the LEFT → flipX = true
    ///
    /// Face-on view for right-handed golfer:
    /// - Camera perpendicular to target line, golfer faces camera
    /// - Target is to golfer's left (viewer's right or left depending on camera side)
    /// - Typically flipX = true (plane goes left toward target)
    public var swingPlaneFlipX: Bool {
        switch self {
        case .downTheLine: true // DTL: plane goes left toward target
        case .faceOn: true // Face-on: plane goes left toward target
        case .unknown: true // Default: plane goes left
        }
    }

    public var displayName: String {
        switch self {
        case .downTheLine: "Down the Line"
        case .faceOn: "Face On"
        case .unknown: "Unknown"
        }
    }

    /// Convert to SwingViewType for 3D pose lifting options
    public var swingViewType: SwingViewType {
        switch self {
        case .downTheLine: .downTheLine
        case .faceOn: .faceOn
        case .unknown: .downTheLine // Default to DTL
        }
    }
}

// MARK: - CameraViewDetectionResult

/// Detection confidence result
public struct CameraViewDetectionResult: Sendable {
    public let view: DetectedCameraView
    public let confidence: Float // 0-1
    public let dtlScore: Float
    public let faceOnScore: Float

    public init(view: DetectedCameraView, confidence: Float, dtlScore: Float, faceOnScore: Float) {
        self.view = view
        self.confidence = confidence
        self.dtlScore = dtlScore
        self.faceOnScore = faceOnScore
    }
}

// MARK: - CameraViewDetector

/// Utility for detecting camera view angle from skeleton pose data
///
/// # Algorithm
/// Analyzes body proportions visible in the frame:
/// - **Down the Line (DTL)**: Shoulders/hips appear narrow (edge-on), vertically aligned
/// - **Face On**: Shoulders/hips appear wide (full width), horizontally spread
///
/// Key metrics:
/// 1. Shoulder width-to-height ratio
/// 2. Hip width-to-height ratio
/// 3. Shoulder vertical alignment (Y-offset between left/right)
/// 4. Body depth indicators from joint positions
public struct CameraViewDetector: Sendable {
    public init() {}

    /// Detect camera view from a sequence of pose frames
    /// - Parameter frames: Array of 2D pose keypoints
    /// - Returns: Detection result with view type and confidence
    public func detectView(from frames: [FrameKeypoints]) -> CameraViewDetectionResult {
        guard frames.count >= 5 else {
            return CameraViewDetectionResult(view: .unknown, confidence: 0, dtlScore: 0, faceOnScore: 0)
        }

        var dtlScore: Float = 0
        var faceOnScore: Float = 0
        var validFrameCount: Float = 0

        // Ear statistics — aggregated across frames for robustness
        // (per-frame ear confidence fluctuates during swing motion)
        var bothEarsCount = 0
        var oneEarCount = 0
        var earFrameCount = 0

        // Analyze first ~30% of frames (address/early backswing for best visibility)
        let analyzeCount = max(5, frames.count / 3)
        let framesToAnalyze = Array(frames.prefix(analyzeCount))

        for frame in framesToAnalyze {
            guard let analysis = analyzeFrame(frame) else { continue }

            dtlScore += analysis.dtlIndicators
            faceOnScore += analysis.faceOnIndicators
            validFrameCount += 1

            // Aggregate ear visibility across frames
            if analysis.earStatus == .bothDetected {
                bothEarsCount += 1
                earFrameCount += 1
            } else if analysis.earStatus == .oneDetected {
                oneEarCount += 1
                earFrameCount += 1
            }
        }

        guard validFrameCount > 0 else {
            return CameraViewDetectionResult(view: .unknown, confidence: 0, dtlScore: 0, faceOnScore: 0)
        }

        // Normalize body-proportion scores
        dtlScore /= validFrameCount
        faceOnScore /= validFrameCount

        // Apply ear signal as a single aggregate decision.
        // Face-on: camera sees both sides of head → both ears detected in majority of frames.
        // DTL: one ear behind head → only one ear detected in majority of frames.
        if earFrameCount > 0 {
            let bothEarFraction = Float(bothEarsCount) / Float(earFrameCount)
            if bothEarFraction > 0.5 {
                // Majority of frames have both ears → face-on
                faceOnScore += 4.0 * bothEarFraction
            } else {
                // Majority of frames have only one ear → DTL
                dtlScore += 4.0 * (1.0 - bothEarFraction)
            }
        }

        // Determine view with confidence
        let totalScore = dtlScore + faceOnScore
        guard totalScore > 0 else {
            return CameraViewDetectionResult(
                view: .unknown,
                confidence: 0,
                dtlScore: dtlScore,
                faceOnScore: faceOnScore
            )
        }

        let view: DetectedCameraView
        let confidence: Float

        if dtlScore > faceOnScore * 1.2 {
            view = .downTheLine
            confidence = min((dtlScore / totalScore) * 1.2, 1.0)
        } else if faceOnScore > dtlScore * 1.2 {
            view = .faceOn
            confidence = min((faceOnScore / totalScore) * 1.2, 1.0)
        } else {
            // Ambiguous — default to face-on (safer: fewer aggressive overrides
            // than DTL, which disables side constraints, forces right-handed, etc.)
            view = .faceOn
            confidence = 0.5
        }

        return CameraViewDetectionResult(
            view: view,
            confidence: confidence,
            dtlScore: dtlScore,
            faceOnScore: faceOnScore
        )
    }

    /// Detect camera view from 3D pose frames (more accurate)
    /// - Parameter frames: Array of 3D pose keypoints
    /// - Returns: Detection result with view type and confidence
    public func detectView(from frames3D: [FrameKeypoints3D]) -> CameraViewDetectionResult {
        guard frames3D.count >= 5 else {
            return CameraViewDetectionResult(view: .unknown, confidence: 0, dtlScore: 0, faceOnScore: 0)
        }

        var dtlScore: Float = 0
        var faceOnScore: Float = 0
        var validFrameCount: Float = 0

        let analyzeCount = max(5, frames3D.count / 3)
        let framesToAnalyze = Array(frames3D.prefix(analyzeCount))

        for frame in framesToAnalyze {
            guard let analysis = analyzeFrame3D(frame) else { continue }

            dtlScore += analysis.dtlIndicators
            faceOnScore += analysis.faceOnIndicators
            validFrameCount += 1
        }

        guard validFrameCount > 0 else {
            return CameraViewDetectionResult(view: .unknown, confidence: 0, dtlScore: 0, faceOnScore: 0)
        }

        dtlScore /= validFrameCount
        faceOnScore /= validFrameCount

        let totalScore = dtlScore + faceOnScore
        guard totalScore > 0 else {
            return CameraViewDetectionResult(
                view: .unknown,
                confidence: 0,
                dtlScore: dtlScore,
                faceOnScore: faceOnScore
            )
        }

        let view: DetectedCameraView
        let confidence: Float

        if dtlScore > faceOnScore * 1.2 {
            view = .downTheLine
            confidence = min((dtlScore / totalScore) * 1.2, 1.0)
        } else if faceOnScore > dtlScore * 1.2 {
            view = .faceOn
            confidence = min((faceOnScore / totalScore) * 1.2, 1.0)
        } else {
            view = .faceOn
            confidence = 0.5
        }

        return CameraViewDetectionResult(
            view: view,
            confidence: confidence,
            dtlScore: dtlScore,
            faceOnScore: faceOnScore
        )
    }

    // MARK: - Private Analysis

    enum EarStatus {
        case bothDetected
        case oneDetected
        case neitherDetected
    }

    private struct FrameAnalysis {
        var dtlIndicators: Float = 0
        var faceOnIndicators: Float = 0
        var earStatus: EarStatus = .neitherDetected
    }

    /// Analyze a single 2D frame for camera view indicators
    private func analyzeFrame(_ frame: FrameKeypoints) -> FrameAnalysis? {
        let keypoints = frame.keypoints

        // Get key joints (using standard indices)
        guard keypoints.count >= 17 else { return nil }

        let leftShoulder = keypoints[safe: KeypointIndex.leftShoulder.rawValue]
        let rightShoulder = keypoints[safe: KeypointIndex.rightShoulder.rawValue]
        let leftHip = keypoints[safe: KeypointIndex.leftHip.rawValue]
        let rightHip = keypoints[safe: KeypointIndex.rightHip.rawValue]

        // Validate confidence — shoulders and hips are required
        guard let ls = leftShoulder, let rs = rightShoulder,
              let lh = leftHip, let rh = rightHip,
              ls.confidence > 0.3, rs.confidence > 0.3,
              lh.confidence > 0.3, rh.confidence > 0.3 else {
            return nil
        }

        // Optional keypoints (may have low confidence)
        let leftEar = keypoints[safe: KeypointIndex.leftEar.rawValue]
        let rightEar = keypoints[safe: KeypointIndex.rightEar.rawValue]
        let leftAnkle = keypoints[safe: KeypointIndex.leftAnkle.rawValue]
        let rightAnkle = keypoints[safe: KeypointIndex.rightAnkle.rawValue]
        let nose = keypoints[safe: KeypointIndex.nose.rawValue]

        var analysis = FrameAnalysis()

        let shoulderWidth = abs(rs.position.x - ls.position.x)
        let hipWidth = abs(rh.position.x - lh.position.x)

        // Compute body height for normalization (nose-to-ankle or shoulder-to-hip fallback)
        let topY: Float = if let n = nose, n.confidence > 0.3 {
            n.position.y
        } else {
            min(ls.position.y, rs.position.y)
        }
        let bottomY: Float = if let la = leftAnkle, let ra = rightAnkle, la.confidence > 0.3, ra.confidence > 0.3 {
            max(la.position.y, ra.position.y)
        } else {
            max(lh.position.y, rh.position.y)
        }
        let bodyHeight = max(bottomY - topY, 0.01)

        // 1. Shoulder/hip width — use normalized when body height is reliable,
        // absolute thresholds when golfer is tiny in frame (normalization unreliable).
        if bodyHeight > 0.05 {
            let normalizedShoulderWidth = shoulderWidth / bodyHeight
            if normalizedShoulderWidth < 0.10 {
                analysis.dtlIndicators += 2.0
            } else if normalizedShoulderWidth > 0.22 {
                analysis.faceOnIndicators += 2.0
            } else if normalizedShoulderWidth < 0.14 {
                analysis.dtlIndicators += 1.0
            } else if normalizedShoulderWidth > 0.18 {
                analysis.faceOnIndicators += 1.0
            }

            let normalizedHipWidth = hipWidth / bodyHeight
            if normalizedHipWidth < 0.08 {
                analysis.dtlIndicators += 1.5
            } else if normalizedHipWidth > 0.15 {
                analysis.faceOnIndicators += 1.5
            }
        } else {
            // Absolute thresholds (golfer is tiny in frame)
            if shoulderWidth < 0.12 {
                analysis.dtlIndicators += 2.0
            } else if shoulderWidth > 0.18 {
                analysis.faceOnIndicators += 2.0
            } else if shoulderWidth < 0.15 {
                analysis.dtlIndicators += 1.0
            } else {
                analysis.faceOnIndicators += 1.0
            }

            if hipWidth < 0.10 {
                analysis.dtlIndicators += 1.5
            } else if hipWidth > 0.15 {
                analysis.faceOnIndicators += 1.5
            }
        }

        // 2. Ear visibility — tracked for aggregate analysis in detectView().
        // Per-frame ear scoring is too volatile (confidence fluctuates during swing).
        // Instead, we record the status and aggregate across all analyzed frames.
        if let le = leftEar, let re = rightEar {
            let leftConfident = le.confidence > 0.3
            let rightConfident = re.confidence > 0.3

            if leftConfident && rightConfident {
                analysis.earStatus = .bothDetected
            } else if leftConfident || rightConfident {
                analysis.earStatus = .oneDetected
            }
        }

        // 3. Torso aspect ratio
        let torsoWidth = max(shoulderWidth, hipWidth)
        let torsoHeight = abs((ls.position.y + rs.position.y) / 2 - (lh.position.y + rh.position.y) / 2)

        if torsoHeight > 0.01 {
            let aspectRatio = torsoWidth / torsoHeight

            if aspectRatio < 0.4 {
                analysis.dtlIndicators += 1.0
            } else if aspectRatio > 0.7 {
                analysis.faceOnIndicators += 1.0
            }
        }

        return analysis
    }

    /// Analyze a single 3D frame for camera view indicators
    private func analyzeFrame3D(_ frame: FrameKeypoints3D) -> FrameAnalysis? {
        guard let leftShoulder = frame.leftShoulder,
              let rightShoulder = frame.rightShoulder,
              let leftHip = frame.leftHip,
              let rightHip = frame.rightHip else {
            return nil
        }

        var analysis = FrameAnalysis()

        // In 3D, we can directly check the Z-depth relationship
        // DTL: Left/right shoulders have similar X but different Z
        // Face-on: Left/right shoulders have similar Z but different X

        let shoulderXDiff = abs(rightShoulder.position.x - leftShoulder.position.x)
        let shoulderZDiff = abs(rightShoulder.position.z - leftShoulder.position.z)

        // DTL: shoulders aligned in X (small X diff), spread in Z (large Z diff)
        if shoulderZDiff > shoulderXDiff * 1.5 {
            analysis.dtlIndicators += 2.0
        }
        // Face-on: shoulders spread in X, aligned in Z
        else if shoulderXDiff > shoulderZDiff * 1.5 {
            analysis.faceOnIndicators += 2.0
        }

        // Same analysis for hips
        let hipXDiff = abs(rightHip.position.x - leftHip.position.x)
        let hipZDiff = abs(rightHip.position.z - leftHip.position.z)

        if hipZDiff > hipXDiff * 1.5 {
            analysis.dtlIndicators += 1.5
        } else if hipXDiff > hipZDiff * 1.5 {
            analysis.faceOnIndicators += 1.5
        }

        return analysis
    }
}

// MARK: - Apple 3D Pose Integration

@available(iOS 17, macOS 14, *)
extension CameraViewDetector {
    /// Detect camera view directly from Apple's cameraOriginMatrix.
    ///
    /// This is the most accurate method when using Apple's 3D pose detection,
    /// as it directly encodes the camera's position relative to the person.
    ///
    /// - Parameter cameraOriginMatrix: The cameraOriginMatrix from VNHumanBodyPose3DObservation
    /// - Returns: Detection result with view type and confidence
    public func detectView(from cameraOriginMatrix: simd_float4x4) -> CameraViewDetectionResult {
        // Extract camera position from translation column
        let cameraPos = SIMD3<Float>(
            cameraOriginMatrix.columns.3.x,
            cameraOriginMatrix.columns.3.y,
            cameraOriginMatrix.columns.3.z
        )

        // Calculate angle in XZ plane (horizontal)
        // 0 = directly in front (Z axis, face-on)
        // π/2 = from the side (X axis, DTL for one side)
        let angleXZ = atan2(cameraPos.x, cameraPos.z)
        let absAngle = abs(angleXZ)

        // Determine view type based on angle
        let view: DetectedCameraView
        let confidence: Float

        if absAngle < 0.35 || absAngle > 2.79 {
            // Camera nearly along Z axis (within ~20° of front/back)
            view = .faceOn
            // Higher confidence when closer to axis
            let deviation = min(absAngle, Float.pi - absAngle)
            confidence = max(0.6, 1.0 - deviation * 1.5)
        } else if absAngle > 1.22, absAngle < 1.92 {
            // Camera nearly along X axis (within ~20° of side)
            view = .downTheLine
            let deviation = abs(absAngle - Float.pi / 2)
            confidence = max(0.6, 1.0 - deviation * 1.5)
        } else {
            // Diagonal view - classify as closer match
            if absAngle < Float.pi / 4 || absAngle > 3 * Float.pi / 4 {
                view = .faceOn
                confidence = 0.5
            } else {
                view = .downTheLine
                confidence = 0.5
            }
        }

        // Calculate DTL and face-on scores for compatibility
        let dtlScore = view == .downTheLine ? confidence : 1.0 - confidence
        let faceOnScore = view == .faceOn ? confidence : 1.0 - confidence

        return CameraViewDetectionResult(
            view: view,
            confidence: confidence,
            dtlScore: dtlScore,
            faceOnScore: faceOnScore
        )
    }
}

// MARK: - Safe Array Access

extension Array {
    fileprivate subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
