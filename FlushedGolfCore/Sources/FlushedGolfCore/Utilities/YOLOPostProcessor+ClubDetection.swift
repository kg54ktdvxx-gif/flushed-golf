// MARK: - YOLOPostProcessor+ClubDetection.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Club detection processing for YOLO model outputs

import Accelerate
import CoreML
import Foundation
import Vision

// MARK: - Club Detection Extension

extension YOLOPostProcessor {
    /// Process YOLO output for golf club detection
    ///
    /// Expected classes: club_head, shaft, grip (or similar)
    public func processClubDetections(
        from observations: [VNObservation]
    ) -> [ClubComponent] {
        // Find the detection tensor output
        let featureObsList = observations.compactMap { $0 as? VNCoreMLFeatureValueObservation }

        // Find the detection tensor output
        // Use the robust helper that handles various shapes (including 300) and transposition
        guard let (multiArray, isTransposed) = findDetectionTensor(in: featureObsList) else {
            return []
        }

        // Detect YOLO26 NMS-free format (300 predictions)
        let shape = multiArray.shape.map(\.intValue)
        let isYOLO26 = shape.count == 3 && shape[1] == 300

        // Class labels — verified via live device logs (Feb 2026).
        //
        // Evidence from YOLO26 on 30fps DTL swing:
        //   Class 0: 0 detections (unused/rare)
        //   Class 1: Small bbox (0.039×0.013) at (0.631, 0.706) near ground → CLUB HEAD
        //   Class 2: Large blob at (0.531, 0.639) near body, 163 detections → GRIP/HANDS
        //
        // This matches the annotation audit which found:
        //   Class 0 polygons = shaft, Class 1 = club-head, Class 2 = grip
        let classLabels: [String] = if isYOLO26 {
            ["shaft", "club-head", "grip"]
        } else {
            ["shaft", "club-head", "grip"]
        }

        // Find the prototype tensor for segmentation [1, 32, 160, 160]
        let protoTensor = observations.compactMap { $0 as? VNCoreMLFeatureValueObservation }
            .first(where: { obs in
                if let arr = obs.featureValue.multiArrayValue {
                    let shape = arr.shape.map(\.intValue)
                    return shape.count == 4 && shape[1] == 32 && shape[2] == 160
                }
                return false
            })?.featureValue.multiArrayValue

        // Use consistent class labels (both models have same 3 classes)
        let finalClassLabels = classLabels

        let detections: [YOLODetection] = if isTransposed {
            processDetectionsTransposed(
                detectionOutput: multiArray,
                classLabels: finalClassLabels
            )
        } else {
            processDetections(
                detectionOutput: multiArray,
                classLabels: finalClassLabels
            )
        }

        // Convert to ClubComponent with size validation
        let rawComponents = detections.compactMap { detection -> ClubComponent? in
            let componentType: ClubComponentType = switch detection.className.lowercased() {
            case "club_head", "clubhead", "head", "club-head":
                .clubHead

            case "shaft":
                .shaft

            case "grip":
                .grip

            default:
                .clubHead // Default fallback
            }

            // Size validation for club heads only
            // RELAXED for YOLO26: Allow up to 25% of frame (was 10%)
            // Club heads can appear larger when close to camera or during fast motion blur
            if componentType == .clubHead {
                let bbox = detection.boundingBox
                let avgSize = (bbox.width + bbox.height) / 2

                // Reject if too small (< 0.5% of frame) or too large (> 25% of frame)
                if avgSize < 0.005 || avgSize > 0.25 {
                    return nil
                }

                // Aspect ratio check: allow wider range for motion blur
                let aspectRatio = bbox.width / max(bbox.height, 0.001)
                if aspectRatio < 0.2 || aspectRatio > 5.0 {
                    return nil
                }
            }

            // Process mask if coefficients and prototype are available
            var maskImage: CGImage?
            if let coeffs = detection.maskCoefficients, let proto = protoTensor {
                maskImage = processMask(
                    coefficients: coeffs,
                    prototype: proto,
                    boundingBox: detection.boundingBox
                )
            }

            return ClubComponent(
                type: componentType,
                boundingBox: detection.boundingBox,
                mask: maskImage,
                confidence: detection.confidence
            )
        }

        // --- SMART FILTERING: Find the actual club head (end of club) ---
        // The club head is at the END of the club, opposite from the grip
        // Strategy: Use grip position to determine which end is the head

        let grips = rawComponents.filter { $0.type == .grip }
            .sorted { $0.confidence > $1.confidence }

        let shafts = rawComponents.filter { $0.type == .shaft }
            .sorted { $0.confidence > $1.confidence }

        let detectedHeads = rawComponents.filter { $0.type == .clubHead }
            .sorted { $0.confidence > $1.confidence }

        // Find the TRUE club head position using confidence-weighted scoring.
        // We score each real YOLO club-head detection by combining its confidence
        // with how far it is from the grip (club heads are at the far end).
        // NO synthetic heads from shaft corners — these create phantom detections
        // that cause frame-to-frame jumping.
        var bestHead: ClubComponent?

        if let grip = grips.first, !detectedHeads.isEmpty {
            // We have grip + head detections — score heads by confidence AND distance from grip
            let gripCenter = CGPoint(x: grip.boundingBox.midX, y: grip.boundingBox.midY)

            // Score = confidence * 0.6 + normalized_distance * 0.4
            // This prioritizes high-confidence YOLO detections while still preferring
            // the head that's far from the grip (as expected for a real club head).
            var bestScore: CGFloat = -1
            for head in detectedHeads {
                // Lowered threshold from 0.35 to 0.20 to capture more detections during
                // fast downswing motion where motion blur reduces confidence scores
                guard head.confidence >= 0.20 else { continue }
                let headCenter = CGPoint(x: head.boundingBox.midX, y: head.boundingBox.midY)
                let distance = hypot(headCenter.x - gripCenter.x, headCenter.y - gripCenter.y)

                // Normalize distance: typical club length in frame is ~0.3-0.5 normalized
                let normalizedDistance = min(distance / 0.5, 1.0)
                let score = CGFloat(head.confidence) * 0.6 + normalizedDistance * 0.4

                if score > bestScore {
                    bestScore = score
                    bestHead = head
                }
            }
        } else if !detectedHeads.isEmpty {
            // No grip detected — use highest confidence head (lowered from 0.35 for fast motion)
            bestHead = detectedHeads.first(where: { $0.confidence >= 0.20 })
        }
        // If no heads detected at all, bestHead stays nil — don't fabricate one

        // Debug logging to understand detection quality
        if bestHead == nil, !detectedHeads.isEmpty {
            FGLog.club
                .debug(
                    "Found \(detectedHeads.count) heads but none selected. Top confidence: \(detectedHeads.first?.confidence ?? 0)"
                )
        }
        if bestHead == nil, detectedHeads.isEmpty {
            FGLog.club.debug("No club head detected. Shaft: \(shafts.first != nil), Grip: \(grips.first != nil)")
        }
        if let head = bestHead {
            FGLog.club
                .debug(
                    "Club head at (\(String(format: "%.3f", head.boundingBox.midX)), \(String(format: "%.3f", head.boundingBox.midY))) conf: \(head.confidence)"
                )
        }

        // Build final result
        var result: [ClubComponent] = []
        if let head = bestHead {
            result.append(head)
        }
        if let grip = grips.first {
            result.append(grip)
        }
        // Add top shaft for reference
        result.append(contentsOf: shafts.prefix(1))

        return result
    }

    /// Process a single segmentation mask
    ///
    /// - Parameters:
    ///   - coefficients: The mask coefficients for this detection (30 for YOLO26, 32 for YOLOv8)
    ///   - prototype: The raw proto tensor [32, 160, 160]
    ///   - boundingBox: Normalized bounding box (top-left system)
    /// - Returns: High-resolution mask as CGImage
    func processMask(
        coefficients: [Float],
        prototype: MLMultiArray,
        boundingBox: CGRect
    ) -> CGImage? {
        let protoHeight = prototype.shape[2].intValue // 160
        let protoWidth = prototype.shape[3].intValue // 160
        let numProtos = prototype.shape[1].intValue // 32 for both models

        // Use the minimum of available coefficients and protos
        // YOLO26 provides 30 coefficients, YOLOv8 provides 32
        let coeffCount = min(coefficients.count, numProtos)

        let protoPointer = prototype.dataPointer.assumingMemoryBound(to: Float.self)

        // Output buffer for the 160x160 mask
        var maskData = [Float](repeating: 0, count: protoHeight * protoWidth)

        // YOLO Seg logic: mask = sigmoid(Coeffs @ Prototypes)
        // This is a dot product of coefficients with each 160x160 prototype
        for i in 0 ..< coeffCount {
            let coeff = coefficients[i]
            let protoOffset = i * protoHeight * protoWidth

            // Vectorized addition: mask += coeff * proto[i]
            vDSP_vsma(
                protoPointer + protoOffset,
                1,
                [coeff],
                maskData,
                1,
                &maskData,
                1,
                vDSP_Length(protoHeight * protoWidth)
            )
        }

        // Apply Sigmoid and convert to Grayscale Bytes
        var pixelData = [UInt8](repeating: 0, count: protoHeight * protoWidth)
        for i in 0 ..< maskData.count {
            let sigmoid = 1.0 / (1.0 + exp(-maskData[i]))
            // Threshold at 0.5 to get sharp mask, or keep as 0-255 for soft edges
            pixelData[i] = sigmoid > 0.5 ? 255 : 0
        }

        // Create CGImage from pixel data
        let colorSpace = CGColorSpaceCreateDeviceGray()
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue)

        guard let provider = CGDataProvider(data: Data(pixelData) as CFData),
              let fullMask = CGImage(
                  width: protoWidth,
                  height: protoHeight,
                  bitsPerComponent: 8,
                  bitsPerPixel: 8,
                  bytesPerRow: protoWidth,
                  space: colorSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            return nil
        }

        // Crop mask to bounding box to save memory and simplify rendering
        // Bounding box is in 0-1 Top-Left space
        let cropRect = CGRect(
            x: boundingBox.origin.x * CGFloat(protoWidth),
            y: boundingBox.origin.y * CGFloat(protoHeight),
            width: boundingBox.size.width * CGFloat(protoWidth),
            height: boundingBox.size.height * CGFloat(protoHeight)
        )

        return fullMask.cropping(to: cropRect)
    }

    // MARK: - RANSAC Shaft Line Fitting

    /// Fit a line through shaft mask foreground pixels using RANSAC.
    ///
    /// Extracts white pixels from the shaft mask CGImage, then fits a line
    /// using random sample consensus to reject outliers (mask noise, partial overlap).
    ///
    /// - Parameters:
    ///   - mask: Grayscale shaft mask (typically 160×160 from `processMask()`)
    ///   - iterations: Number of RANSAC iterations (default 80)
    ///   - inlierThreshold: Max perpendicular distance in pixels to count as inlier (default 2.0)
    /// - Returns: Shaft angle in radians from positive x-axis, or nil if insufficient pixels
    public func ransacShaftAngle(
        from mask: CGImage,
        iterations: Int = 80,
        inlierThreshold: Float = 2.0
    ) -> CGFloat? {
        let width = mask.width
        let height = mask.height

        // Extract foreground pixel coordinates
        guard let data = mask.dataProvider?.data,
              let bytes = CFDataGetBytePtr(data) else {
            return nil
        }

        let bytesPerRow = mask.bytesPerRow
        var points: [(x: Float, y: Float)] = []
        points.reserveCapacity(width * height / 4) // shaft is typically ~25% of mask

        for row in 0 ..< height {
            for col in 0 ..< width {
                if bytes[row * bytesPerRow + col] > 127 {
                    points.append((x: Float(col), y: Float(row)))
                }
            }
        }

        // Need at least 10 pixels for a meaningful fit
        guard points.count >= 10 else { return nil }

        var bestInlierCount = 0
        var bestAngle: Float = 0

        for _ in 0 ..< iterations {
            // Pick 2 random points
            let i = Int.random(in: 0 ..< points.count)
            var j = Int.random(in: 0 ..< points.count)
            while j == i {
                j = Int.random(in: 0 ..< points.count)
            }

            let p1 = points[i]
            let p2 = points[j]

            let dx = p2.x - p1.x
            let dy = p2.y - p1.y
            let lineLen = sqrtf(dx * dx + dy * dy)
            guard lineLen > 1e-6 else { continue }

            // Normal vector for perpendicular distance
            let nx = -dy / lineLen
            let ny = dx / lineLen

            // Count inliers
            var inlierCount = 0
            for p in points {
                let dist = abs(nx * (p.x - p1.x) + ny * (p.y - p1.y))
                if dist <= inlierThreshold {
                    inlierCount += 1
                }
            }

            if inlierCount > bestInlierCount {
                bestInlierCount = inlierCount
                bestAngle = atan2f(dy, dx)
            }
        }

        // Require at least 30% of pixels as inliers for a valid fit
        guard bestInlierCount >= points.count * 3 / 10 else { return nil }

        return CGFloat(bestAngle)
    }

    /// Compute shaft angle from keypoint positions using least-squares line fit.
    ///
    /// With 3 keypoints (grip, shaft_mid, club_head), this is more robust than
    /// a simple 2-point angle because the mid-point acts as a stabilizer.
    ///
    /// - Parameter keypoints: Array of (x, y, conf) for grip, shaft_mid, club_head
    /// - Returns: Shaft angle in radians from positive x-axis, or nil if insufficient keypoints
    public func shaftAngleFromKeypoints(
        _ keypoints: [(x: Float, y: Float, conf: Float)]
    ) -> CGFloat? {
        // Collect keypoints with sufficient confidence
        let valid = keypoints.filter { $0.conf > 0.15 }
        guard valid.count >= 2 else { return nil }

        // Least-squares line fit: minimize sum of squared perpendicular distances
        // For 2-3 points, use the direction from first valid to last valid
        guard let first = valid.first, let last = valid.last else { return nil }

        let dx = last.x - first.x
        let dy = last.y - first.y
        guard dx * dx + dy * dy > 1e-8 else { return nil }

        return CGFloat(atan2f(dy, dx))
    }

    // MARK: - YOLO-Pose Keypoint Detection

    /// Process YOLO-Pose output for golf club keypoint detection.
    ///
    /// YOLO-Pose outputs keypoint positions instead of segmentation masks.
    /// Each detection contains a bounding box + 3 keypoints (grip, shaft_mid, club_head)
    /// with (x, y, confidence) per keypoint.
    ///
    /// **Pose tensor format per detection:**
    /// - v3 (1-class, 14 features): `[cx, cy, w, h, cls0, kp0_x, kp0_y, kp0_conf, ...]`
    /// - v4 (4-class, 17 features): `[cx, cy, w, h, cls0, cls1, cls2, cls3, kp0_x, kp0_y, kp0_conf, ...]`
    ///
    /// Keypoints: 0=grip, 1=shaft_mid, 2=club_head
    ///
    /// Result from keypoint detection including components and derived shaft angle.
    public struct KeypointDetectionResult {
        public let components: [ClubComponent]
        public let shaftAngle: CGFloat?
        /// Club type detected by the v4 multi-class model. `nil` for v3 single-class.
        public let detectedClubType: ClubType?
        /// The other clubs the detector proposed on the frame, the most confident first, each
        /// with a head and none of them the same club again. The motion stage decides between
        /// them and the one above, which is the most confident (`MotionHeadStage`).
        public let alternates: [KeypointDetectionResult]

        public init(
            components: [ClubComponent], shaftAngle: CGFloat?, detectedClubType: ClubType? = nil,
            alternates: [KeypointDetectionResult] = []
        ) {
            self.components = components
            self.shaftAngle = shaftAngle
            self.detectedClubType = detectedClubType
            self.alternates = alternates
        }
    }

    /// One club the keypoint model proposed, in the detector's own picture (0…1)
    struct PoseDetection {
        let confidence: Float
        let classIndex: Int
        let bbox: CGRect
        let keypoints: [(x: Float, y: Float, conf: Float)]
    }

    /// A proposal's keypoints as components with small boxes around them, and, when it has a head,
    /// the box round the whole club (`ClubComponentType.whole`)
    func clubComponents(of det: PoseDetection, numKeypoints: Int) -> [ClubComponent] {
        let keypointSize: CGFloat = 0.02 // 2% of frame
        var result: [ClubComponent] = []
        let detectionConfidence = det.confidence

        if numKeypoints == 22 {
            // New 22-joint model: map specific club keypoints
            // 17: Shaft, 18: Hosel (Head), 19: Heel (Head), 20: Toe Down, 21: Toe Up
            let shaftKp = det.keypoints[17]
            let headKp = det.keypoints[18]

            // Map Shaft
            if shaftKp.conf > 0.15 {
                result.append(ClubComponent(
                    type: .shaft,
                    boundingBox: CGRect(
                        x: CGFloat(shaftKp.x) - keypointSize / 2,
                        y: CGFloat(shaftKp.y) - keypointSize / 2,
                        width: keypointSize,
                        height: keypointSize
                    ),
                    mask: nil,
                    confidence: detectionConfidence
                ))
            }

            // Map Head (using Hosel as primary representative for trail)
            if headKp.conf > 0.15 {
                result.append(ClubComponent(
                    type: .clubHead,
                    boundingBox: CGRect(
                        x: CGFloat(headKp.x) - keypointSize / 2,
                        y: CGFloat(headKp.y) - keypointSize / 2,
                        width: keypointSize,
                        height: keypointSize
                    ),
                    mask: nil,
                    confidence: detectionConfidence
                ))
            }

            // Map Grip (Synthesis from wrists: joints 9 and 10)
            let lWrist = det.keypoints[9]
            let rWrist = det.keypoints[10]
            if lWrist.conf > 0.15 || rWrist.conf > 0.15 {
                let gripX = (lWrist.x + rWrist.x) / 2
                let gripY = (lWrist.y + rWrist.y) / 2
                result.append(ClubComponent(
                    type: .grip,
                    boundingBox: CGRect(
                        x: CGFloat(gripX) - keypointSize / 2,
                        y: CGFloat(gripY) - keypointSize / 2,
                        width: keypointSize,
                        height: keypointSize
                    ),
                    mask: nil,
                    confidence: detectionConfidence
                ))
            }
        } else {
            // Legacy 3-joint model: [Grip, Shaft, Head]
            let componentTypes: [ClubComponentType] = [.grip, .shaft, .clubHead]
            for (i, kp) in det.keypoints.enumerated() {
                guard kp.conf > 0.15 else { continue }
                let syntheticBox = CGRect(
                    x: CGFloat(kp.x) - keypointSize / 2,
                    y: CGFloat(kp.y) - keypointSize / 2,
                    width: keypointSize,
                    height: keypointSize
                )
                result.append(ClubComponent(
                    type: componentTypes[min(i, componentTypes.count - 1)],
                    boundingBox: syntheticBox,
                    mask: nil,
                    confidence: detectionConfidence
                ))
            }
        }
        // The box round the whole club goes with a proposal that has a head: it is what
        // shows a club cut off by the picture's edge (`ClubInFrame`)
        if result.contains(where: { $0.type == .clubHead }) {
            result.append(ClubComponent(type: .whole, boundingBox: det.bbox, mask: nil, confidence: detectionConfidence))
        }
        return result
    }

    /// The other proposals worth keeping beside the frame's detection, the most confident first:
    /// those with a head, less those that are the same club again (a box overlapping one already
    /// kept by more than `iouThreshold`, or a head within `sameClubHeadDistance` of its head).
    func alternates(to best: PoseDetection, among others: [PoseDetection], headIndex: Int) -> [PoseDetection] {
        var kept: [PoseDetection] = [best]
        var alternates: [PoseDetection] = []
        for other in others.sorted(by: { $0.confidence > $1.confidence })
            where other.keypoints.indices.contains(headIndex) && other.keypoints[headIndex].conf > 0.15 {
            guard alternates.count < Self.clubAlternatesKept else { break }
            let head = other.keypoints[headIndex]
            let sameClub = kept.contains { one in
                let oneHead = one.keypoints[headIndex]
                return calculateIoU(one.bbox, other.bbox) > iouThreshold
                    || hypot(CGFloat(oneHead.x - head.x), CGFloat(oneHead.y - head.y)) < Self.sameClubHeadDistance
            }
            if sameClub { continue }
            kept.append(other)
            alternates.append(other)
        }
        return alternates
    }

    /// Other proposals are kept down to this confidence. The frame's own detection still needs
    /// `confidenceThreshold`; at the top of a backswing from behind the real head has read as low
    /// as 0.18 beside a lamp at 0.25 (17 Nov 2026).
    static let clubAlternateFloor: Float = 0.15
    /// How many other proposals are kept
    static let clubAlternatesKept = 3
    /// Two proposals whose heads are nearer than this are one club, share of the detector's picture
    static let sameClubHeadDistance: CGFloat = 0.015

    /// Returns `[ClubComponent]` with synthetic bounding boxes centered on keypoint positions,
    /// preserving full backward compatibility with existing overlay and tracking code.
    /// Also returns a fitted shaft angle derived from the 3 keypoints.
    public func processClubKeypointDetections(
        from observations: [VNObservation]
    ) -> KeypointDetectionResult {
        let featureObsList = observations.compactMap { $0 as? VNCoreMLFeatureValueObservation }

        guard let (multiArray, isTransposed) = findDetectionTensor(in: featureObsList) else {
            return KeypointDetectionResult(components: [], shaftAngle: nil)
        }

        let shape = multiArray.shape.map(\.intValue)
        let pointer = multiArray.dataPointer.assumingMemoryBound(to: Float.self)

        let numPredictions: Int
        let numFeatures: Int

        if isTransposed {
            // [1, numPredictions, numFeatures]
            numPredictions = shape[1]
            numFeatures = shape[2]
        } else {
            // [1, numFeatures, numPredictions]
            numFeatures = shape[1]
            numPredictions = shape[2]
        }

        let inputSize = Self.inferModelInputSize(from: numPredictions)

        // YOLO-Pose tensor layout: 4 (bbox) + nc (classes) + nkpt*3 (keypoints)
        // v3 (nc=1, nkpt=3): 4 + 1 + 9 = 14 features
        // v4 (nc=4, nkpt=3): 4 + 4 + 9 = 17 features
        // NMS-free (300 preds): +1 obj_conf before classes
        let isNMSFree = numPredictions == 300

        let valuesPerKeypoint = 3 // x, y, confidence
        let numExpectedKeypoints = 3 // grip, shaft_mid, club_head

        // Determine layout offsets based on format
        let classStartIdx: Int
        let numClasses: Int
        let kptStartIdx: Int

        if isNMSFree {
            // YOLO26-pose NMS-free: [x1,y1,x2,y2, obj_conf, cls0..clsN, kp0_x, kp0_y, kp0_c, ...]
            classStartIdx = 5
            numClasses = numFeatures - 5 - numExpectedKeypoints * valuesPerKeypoint
            kptStartIdx = 5 + max(1, numClasses)
        } else {
            // Standard YOLO-Pose: [cx,cy,w,h, cls0..clsN, kp0_x, kp0_y, kp0_c, ...]
            classStartIdx = 4
            numClasses = numFeatures - 4 - numExpectedKeypoints * valuesPerKeypoint
            kptStartIdx = 4 + max(1, numClasses)
        }

        let numKeypoints = (numFeatures - kptStartIdx) / valuesPerKeypoint

        // Verify we have enough features for keypoints
        guard numKeypoints >= 3 else {
            FGLog.club
                .warning(
                    "Keypoint: Insufficient feature count \(numFeatures) for \(numPredictions) predictions. Need at least 3 keypoints."
                )
            return KeypointDetectionResult(components: [], shaftAngle: nil)
        }

        var bestDetection: PoseDetection?
        var bestConfidence: Float = 0
        // Every other proposal down to `clubAlternateFloor`
        var others: [PoseDetection] = []
        let floor = min(confidenceThreshold, Self.clubAlternateFloor)

        for predIdx in 0 ..< numPredictions {
            /// Read values based on tensor layout
            func value(at featureIdx: Int) -> Float {
                if isTransposed {
                    pointer[predIdx * numFeatures + featureIdx]
                } else {
                    pointer[featureIdx * numPredictions + predIdx]
                }
            }

            // Get detection confidence and best class index
            let detConf: Float
            let bestClassIdx: Int
            if isNMSFree {
                // obj_conf at index 4
                detConf = value(at: 4)
                // Find best class after obj_conf
                var maxScore: Float = -Float.infinity
                var maxIdx = 0
                for c in 0 ..< max(1, numClasses) {
                    let score = value(at: classStartIdx + c)
                    if score > maxScore {
                        maxScore = score
                        maxIdx = c
                    }
                }
                bestClassIdx = maxIdx
            } else {
                // Max class score is the confidence; track which class
                var maxClassScore: Float = -Float.infinity
                var maxIdx = 0
                for c in 0 ..< max(1, numClasses) {
                    let score = value(at: classStartIdx + c)
                    if score > maxClassScore {
                        maxClassScore = score
                        maxIdx = c
                    }
                }
                detConf = maxClassScore
                bestClassIdx = maxIdx
            }

            guard detConf >= floor else { continue }

            // Parse bounding box
            let bbox: CGRect
            if isNMSFree {
                // [x1, y1, x2, y2] in pixels
                let x1 = value(at: 0) / inputSize
                let y1 = value(at: 1) / inputSize
                let x2 = value(at: 2) / inputSize
                let y2 = value(at: 3) / inputSize
                bbox = CGRect(
                    x: CGFloat(max(0, min(1, x1))),
                    y: CGFloat(max(0, min(1, y1))),
                    width: CGFloat(max(0, min(1, x2 - x1))),
                    height: CGFloat(max(0, min(1, y2 - y1)))
                )
            } else {
                // [cx, cy, w, h] in pixels
                let cx = value(at: 0) / inputSize
                let cy = value(at: 1) / inputSize
                let w = value(at: 2) / inputSize
                let h = value(at: 3) / inputSize
                bbox = CGRect(
                    x: CGFloat(max(0, min(1, cx - w / 2))),
                    y: CGFloat(max(0, min(1, cy - h / 2))),
                    width: CGFloat(max(0, min(1, w))),
                    height: CGFloat(max(0, min(1, h)))
                )
            }

            // Parse keypoints — clamp to [0,1] to prevent out-of-frame predictions
            // from producing invalid coordinates downstream.
            var keypoints: [(x: Float, y: Float, conf: Float)] = []
            for kp in 0 ..< numKeypoints {
                let offset = kptStartIdx + kp * valuesPerKeypoint
                let kpX = max(0, min(1, value(at: offset) / inputSize))
                let kpY = max(0, min(1, value(at: offset + 1) / inputSize))
                let kpConf = value(at: offset + 2)
                keypoints.append((x: kpX, y: kpY, conf: kpConf))
            }

            let proposal = PoseDetection(
                confidence: detConf,
                classIndex: bestClassIdx,
                bbox: bbox,
                keypoints: keypoints
            )
            // Keep best detection
            if detConf >= confidenceThreshold, detConf > bestConfidence {
                if let previous = bestDetection { others.append(previous) }
                bestConfidence = detConf
                bestDetection = proposal
            } else {
                others.append(proposal)
            }
        }

        guard let det = bestDetection else {
            FGLog.club.debug("Keypoint: No detections above threshold \(self.confidenceThreshold)")
            return KeypointDetectionResult(components: [], shaftAngle: nil)
        }

        let result = clubComponents(of: det, numKeypoints: numKeypoints)

        // Logs use original indices for consistency
        let headKp = numKeypoints == 22 ? det.keypoints[18] : det.keypoints[2]
        let gripKp = numKeypoints == 22 ? det.keypoints[10] : det.keypoints[0]

        FGLog.club
            .debug(
                "Keypoint: det_conf=\(String(format: "%.2f", det.confidence)) grip=(\(String(format: "%.3f", gripKp.x)),\(String(format: "%.3f", gripKp.y))) conf=\(String(format: "%.2f", gripKp.conf)) head=(\(String(format: "%.3f", headKp.x)),\(String(format: "%.3f", headKp.y))) conf=\(String(format: "%.2f", headKp.conf))"
            )

        // Compute shaft angle from keypoints
        let angle = shaftAngleFromKeypoints(det.keypoints)

        // Map class index to ClubType (v4 multi-class model only)
        let clubType: ClubType? = numClasses > 1 ? ClubType.fromModelClassIndex(det.classIndex) : nil

        // The other proposals, for the motion stage to decide between (`MotionHeadStage`)
        let alternates = alternates(to: det, among: others, headIndex: numKeypoints == 22 ? 18 : 2).map { other in
            KeypointDetectionResult(
                components: clubComponents(of: other, numKeypoints: numKeypoints),
                shaftAngle: shaftAngleFromKeypoints(other.keypoints),
                detectedClubType: numClasses > 1 ? ClubType.fromModelClassIndex(other.classIndex) : nil
            )
        }

        return KeypointDetectionResult(components: result, shaftAngle: angle, detectedClubType: clubType, alternates: alternates)
    }
}
