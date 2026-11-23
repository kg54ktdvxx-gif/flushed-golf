// MARK: - PipelineStagePostImpact.swift

// FlushedGolfCore
// Pass 2 Stages 4-7: Impact refinement, club speed, swing plane, ball flight,
// shot outcome, and validation.

import CoreMedia
import CoreVideo
import Foundation
import OSLog

// MARK: - PipelineStagePostImpact

/// Encapsulates the final Pass 2 stages that run after biomechanics:
/// - Stage 4: Impact frame refinement
/// - Stage 4b: Club speed calculation
/// - Stage 4c: Swing plane analysis (DTL only)
/// - Stage 5: Ball flight analysis
/// - Stage 6: Shot outcome prediction
/// - Stage 7: Normative validation
enum PipelineStagePostImpact {
    struct Result: Sendable {
        let metrics: SwingMetrics?
        let ballFlight: BallFlightResult?
        let shotOutcome: ShotOutcome?
        let validationResult: SwingValidationResult?
        var warnings: [PipelineWarning] = []
    }

    /// Runs all post-impact stages.
    ///
    /// - Parameters:
    ///   - frameMap: Mutable frame map (impact refinement updates phases).
    ///   - context: Shared pipeline context.
    ///   - bioResult: Output from the biomechanics stage.
    ///   - finalPhases: Refined phase detections.
    ///   - bioMetrics: Initial metrics from biomechanics (may be enhanced with club speed/plane).
    ///   - ballFlightService: Ball flight analysis service.
    ///   - outcomeService: Shot outcome prediction service.
    ///   - source: Frame source for ball flight re-read (fallback path).
    ///   - retainedPostImpactFrames: Pre-retained pixel buffers from Pass 1.
    ///   - timing: Timing collector for stage duration recording.
    /// - Returns: Result containing final metrics, ball flight, shot outcome, and validation.
    static func run(
        frameMap: inout [Int: FrameData],
        context: PipelineStageContext,
        bioResult: BiomechanicsStageResult,
        finalPhases: [SwingPhaseDetection],
        bioMetrics: SwingMetrics?,
        ballFlightService: any BallFlightService,
        outcomeService: ShotOutcomeService,
        source: any FrameSource,
        retainedPostImpactFrames: inout [(CVPixelBuffer, Int, TimeInterval, CMTime)],
        timing: inout PipelineTimingCollector
    ) async throws -> Result {
        var metrics = bioMetrics
        var stageWarnings: [PipelineWarning] = []

        // --- Stage 4: Impact Refinement ---
        let impactRefinementStart = CFAbsoluteTimeGetCurrent()
        // COORDINATE SPACE: Impact refinement uses display-space club/pose positions for velocity.
        // A found swing's impact is the head's arrival at address (±1 frame on the reviewed clips)
        // or the strike sound; peak image speed falls 4–7 frames earlier at 211 fps. Refine only
        // model-labelled impacts.
        if let swing = context.clubSwing {
            FGLog.pipeline.info("Impact from the found swing: f\(swing.impact.frameIndex, privacy: .public) (no velocity refinement)")
        } else if let initialImpact = SwingAnalysisPipeline.keyFrame(of: .impact, in: frameMap) {
            let refinedImpactIndex = refineImpactFrame(
                initialFrameIndex: initialImpact.frameIndex,
                frameMap: frameMap,
                windowSize: 15
            )

            if refinedImpactIndex != initialImpact.frameIndex {
                FGLog.pipeline
                    .info(
                        "Impact refined: frame \(initialImpact.frameIndex) → \(refinedImpactIndex) (delta: \(refinedImpactIndex - initialImpact.frameIndex))"
                    )
                // Remove .impact from old frame
                if let oldFrame = frameMap[initialImpact.frameIndex] {
                    let oldPhase = SwingPhaseDetection(
                        frameIndex: oldFrame.frameIndex,
                        timestamp: oldFrame.timestamp,
                        phase: .midDownswing,
                        confidence: oldFrame.phase?.confidence ?? 0.0,
                        boundingBox: oldFrame.phase?.boundingBox,
                        allConfidences: oldFrame.phase?.allConfidences ?? [:]
                    )

                    var updated = oldFrame
                    updated.pixelBuffer = nil
                    updated.phase = oldPhase
                    frameMap[initialImpact.frameIndex] = updated
                }

                // Set new frame as impact
                if let newFrame = frameMap[refinedImpactIndex] {
                    let newPhase = SwingPhaseDetection(
                        frameIndex: newFrame.frameIndex,
                        timestamp: newFrame.timestamp,
                        phase: .impact,
                        confidence: 1.0,
                        boundingBox: newFrame.phase?.boundingBox,
                        allConfidences: newFrame.phase?.allConfidences ?? [:]
                    )

                    var updated = newFrame
                    updated.pixelBuffer = nil
                    updated.phase = newPhase
                    frameMap[refinedImpactIndex] = updated
                }
            }
        }

        timing.recordImpactRefinement(startTime: impactRefinementStart)
        FGLog.pipeline
            .info(
                "Stage 4 [Impact Refinement] \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - impactRefinementStart))s"
            )

        // --- Stage 4b: Club Speed Calculation ---
        if var currentMetrics = metrics {
            let clubDetections = context.sortedIndices.compactMap { frameMap[$0]?.club }
            if !clubDetections.isEmpty {
                let speedCalculator = ClubSpeedCalculator()
                let speedResult = speedCalculator.calculateSpeedWithPhases(
                    clubDetections: clubDetections,
                    phaseDetections: finalPhases,
                    frameRate: Float(context.frameRate)
                )
                if let speed = speedResult {
                    currentMetrics = currentMetrics.withClubSpeed(
                        speedAtImpact: speed.speedAtImpact,
                        peakSpeed: speed.peakSpeed
                    )
                    FGLog.pipeline.info(
                        "🏌️ Club speed: peak=\(String(format: "%.1f", speed.peakSpeed))mph, impact=\(speed.speedAtImpact.map { String(format: "%.1f", $0) } ?? "nil")mph (confidence: \(String(format: "%.0f%%", speed.confidence * 100)))"
                    )
                }
            }

            // --- Stage 4c: Swing Plane Analysis (DTL only) ---
            if bioResult.cameraView == .downTheLine {
                let planeResult = computeSwingPlaneDeviation(
                    frameMap: frameMap,
                    finalPhases: finalPhases,
                    clubType: context.clubType,
                    sortedIndices: context.sortedIndices
                )
                if let (avgDeviation, maxDeviation, trend) = planeResult {
                    currentMetrics = currentMetrics.withSwingPlane(
                        averageDeviation: avgDeviation,
                        maxDeviation: maxDeviation,
                        trend: trend
                    )
                    FGLog.pipeline.info(
                        "📐 Swing plane: avgDeviation=\(String(format: "%.1f", avgDeviation))°, maxDeviation=\(String(format: "%.1f", maxDeviation))°, trend=\(trend.rawValue)"
                    )
                }
            }

            metrics = currentMetrics
        }

        // --- Stage 5: Ball Flight Analysis ---
        let ballFlightStart = CFAbsoluteTimeGetCurrent()
        // COORDINATE SPACE: Ball flight uses raw pixel buffers (storage space) for detection.
        // DTL: Ball moves away from camera (depth change, not lateral), so 2D YOLO detection
        // gets at most 1-2 frames before the ball shrinks below detection threshold.
        // Kalman tracker extrapolates zero-velocity → carry=0yd (garbage). Skip entirely.
        var ballFlight: BallFlightResult?
        if !ballFlightService.canTrackBall {
            // No ball detection model in the app: nothing to look for the ball with
            FGLog.pipeline.info("Ball flight: skipped (no ball detection model in the app)")
        } else if bioResult.cameraView == .downTheLine {
            FGLog.pipeline.info("Ball flight: skipped (DTL view — ball moves in depth, 2D detection unreliable)")
            stageWarnings.append(PipelineWarning(
                code: "BALL_FLIGHT_DTL_SKIPPED",
                message: "Ball flight analysis is not available for down-the-line videos. Use a face-on camera angle for ball flight tracking.",
                stage: "ball_flight"
            ))
        } else if let impactTime = frameMap.values.first(where: { $0.phase?.phase == .impact })?.presentationTime {
            var flightFrames: [FrameData] = []

            if !retainedPostImpactFrames.isEmpty {
                let retainedCount = retainedPostImpactFrames.count
                FGLog.pipeline.info(
                    "Ball flight: using \(retainedCount) retained frames (skipping video re-read)"
                )
                for (buffer, idx, ts, pts) in retainedPostImpactFrames {
                    flightFrames.append(FrameData(
                        frameIndex: idx,
                        timestamp: ts,
                        presentationTime: pts,
                        pixelBuffer: buffer,
                        frameRate: context.frameRate
                    ))
                }
                timing.markUsedRetainedFrames()
            } else {
                FGLog.pipeline.info("Ball flight: re-reading video for post-impact frames (no retained buffers)")
                let range = CMTimeRange(start: impactTime, duration: CMTime(seconds: 1.0, preferredTimescale: 600))
                let postImpactStream = try await source.frames(in: range)

                for try await frame in postImpactStream {
                    flightFrames.append(FrameData(
                        frameIndex: frame.id,
                        timestamp: frame.seconds,
                        presentationTime: frame.timestamp,
                        pixelBuffer: frame.pixelBuffer,
                        frameRate: context.frameRate
                    ))
                }
            }

            if !flightFrames.isEmpty {
                do {
                    ballFlight = try await ballFlightService.analyzeBallFlight(
                        frames: flightFrames,
                        swingMetrics: metrics,
                        clubType: context.clubType,
                        environment: .standard,
                        options: .default,
                        displayOrientation: context.displayOrientation
                    )
                } catch {
                    FGLog.pipeline.warning("Ball flight analysis failed: \(error.localizedDescription)")
                    stageWarnings.append(PipelineWarning(
                        code: "BALL_FLIGHT_FAILED",
                        message: "Ball flight analysis failed: \(error.localizedDescription)",
                        stage: "ball_flight"
                    ))
                    ballFlight = nil
                }
            }
        }

        if let flight = ballFlight {
            FGLog.pipeline.info(
                "Ball flight: carry=\(String(format: "%.0f", flight.flightMetrics.carryDistance))yd, apex=\(String(format: "%.0f", flight.flightMetrics.apexHeight))ft, launch=\(String(format: "%.1f", flight.launchConditions.launchAngle))°, spin=\(String(format: "%.0f", flight.launchConditions.spinRate))rpm, detections=\(flight.detectedPositions.count), confidence=\(flight.launchConditions.confidence.map { String(format: "%.1f", $0) } ?? "nil")"
            )
            // Warn when launch conditions are estimated from 2D heuristics
            if let confidence = flight.launchConditions.confidence, confidence < 0.5 {
                stageWarnings.append(PipelineWarning(
                    code: "BALL_FLIGHT_HEURISTIC",
                    message: "Ball flight metrics are estimated from 2D video. Speed, distance, and spin values are approximate.",
                    stage: "ball_flight"
                ))
            }
        } else if frameMap.values.contains(where: { $0.phase?.phase == .impact }) {
            FGLog.pipeline.info("Ball flight: no result")
        }

        // Release retained pixel buffers
        retainedPostImpactFrames.removeAll()

        timing.recordBallFlight(startTime: ballFlightStart)
        FGLog.pipeline
            .info("Stage 5 [Ball Flight] \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - ballFlightStart))s")

        // --- Stage 6: Shot Outcome Prediction ---
        let shotOutcomeStart = CFAbsoluteTimeGetCurrent()
        // COORDINATE SPACE: Shot outcome uses display-space club detections.
        // D-Plane analysis requires face-on view — 2D bounding box deltas are meaningless
        // for DTL (horizontal movement is mostly depth, not actual club path).
        var shotOutcome: ShotOutcome?
        if bioResult.cameraView == .faceOn,
           let impactFrameIdx = SwingAnalysisPipeline.keyFrame(of: .impact, in: frameMap)?.frameIndex {
            let clubDetections = frameMap.compactMapValues { $0.club }
            shotOutcome = await outcomeService.predictOutcome(
                from: clubDetections,
                impactFrameIndex: impactFrameIdx
            )
        }

        if let outcome = shotOutcome {
            FGLog.pipeline.info(
                "Shot outcome: \(String(describing: outcome.shape)), face=\(String(format: "%.1f", outcome.faceAngleDegrees))°, path=\(String(format: "%.1f", outcome.clubPathDegrees))°, confidence=\(String(format: "%.0f%%", outcome.confidence * 100))"
            )
        } else if bioResult.cameraView != .faceOn {
            FGLog.pipeline.info("Shot outcome: skipped (DTL view — 2D path analysis requires face-on)")
        } else {
            FGLog.pipeline.info("Shot outcome: not computed (no impact frame)")
        }

        timing.recordShotOutcome(startTime: shotOutcomeStart)
        FGLog.pipeline
            .info("Stage 6 [Shot Outcome] \(String(format: "%.3f", CFAbsoluteTimeGetCurrent() - shotOutcomeStart))s")

        // Stage 7 (CaddieSet normative validation) was removed on 23 Nov 2026: its figures did not
        // ship (their terms are not recorded) and the score was shown nowhere.
        let validationResult: SwingValidationResult? = nil

        return Result(
            metrics: metrics,
            ballFlight: ballFlight,
            shotOutcome: shotOutcome,
            validationResult: validationResult,
            warnings: stageWarnings
        )
    }

    // MARK: - Private Helpers

    /// Finds the frame with maximum 2D club head velocity within a window.
    ///
    /// Impact occurs at peak club head speed — the frame just before ball contact
    /// causes deceleration. Uses full 2D velocity magnitude (not Y-axis only)
    /// because horizontal motion is significant in both face-on and DTL views.
    private static func refineImpactFrame(initialFrameIndex: Int, frameMap: [Int: FrameData], windowSize: Int) -> Int {
        let start = initialFrameIndex - windowSize
        let end = initialFrameIndex + windowSize

        var maxVelocity: Float = 0
        var impactFrame = initialFrameIndex

        for i in start ..< end {
            guard let current = frameMap[i], let next = frameMap[i + 1] else { continue }

            guard let p1 = getClubHeadPosition(in: current),
                  let p2 = getClubHeadPosition(in: next) else { continue }

            let dt = Float(next.timestamp - current.timestamp)
            guard dt > 0.0001 else { continue }

            // 2D velocity magnitude — captures both horizontal and vertical motion
            let dx = p2.x - p1.x
            let dy = p2.y - p1.y
            let velocity = sqrt(dx * dx + dy * dy) / dt

            if velocity > maxVelocity {
                maxVelocity = velocity
                impactFrame = i + 1
            }
        }

        return impactFrame
    }

    /// Computes swing plane deviation during the downswing.
    private static func computeSwingPlaneDeviation(
        frameMap: [Int: FrameData],
        finalPhases: [SwingPhaseDetection],
        clubType: ClubType,
        sortedIndices: [Int]
    ) -> (Float, Float, PlaneDeviationTrend)? {
        let clubCategory = SimplifiedClubCategory(clubName: clubType.displayName)?.toClubCategory() ?? .midIron
        let config = SwingPlaneConfiguration(clubCategory: clubCategory)

        let downswingPhases: Set<SwingPhase> = [.midDownswing, .impact]
        let downswingIndices = finalPhases
            .filter { downswingPhases.contains($0.phase) }
            .map(\.frameIndex)
        let downswingSet = Set(downswingIndices)

        var deviations: [Float] = []

        let addressFrame = sortedIndices.lazy.compactMap { frameMap[$0] }
            .first { $0.phase?.phase == .address }
        let ballPosition: CGPoint
        if let pose = addressFrame?.pose {
            let leftAnkle = pose.keypoint(at: .leftAnkle)
            let rightAnkle = pose.keypoint(at: .rightAnkle)
            let midX = ((leftAnkle?.x ?? 0.5) + (rightAnkle?.x ?? 0.5)) / 2
            let groundY = max(leftAnkle?.y ?? 0.9, rightAnkle?.y ?? 0.9) + 0.03
            ballPosition = CGPoint(x: CGFloat(midX), y: CGFloat(min(groundY, 1.0)))
        } else {
            ballPosition = CGPoint(x: 0.5, y: 0.93)
        }

        for idx in sortedIndices where downswingSet.contains(idx) {
            guard let frame = frameMap[idx] else { continue }

            var trackingPoint: CGPoint?
            if let clubHead = frame.club?.clubHead {
                trackingPoint = CGPoint(x: clubHead.center.x, y: clubHead.center.y)
            } else if let pose = frame.pose {
                if let wrist = pose.leftWrist {
                    trackingPoint = CGPoint(x: CGFloat(wrist.x), y: CGFloat(wrist.y))
                }
            }

            guard let point = trackingPoint else { continue }

            let (_, deviation) = SwingPlaneGeometry.checkPointOnPlane(
                point: point,
                ballPosition: ballPosition,
                config: config
            )
            deviations.append(deviation)
        }

        guard deviations.count >= 3 else { return nil }

        let avgDeviation = deviations.reduce(0, +) / Float(deviations.count)
        let maxDeviation = deviations.map { abs($0) }.max() ?? 0

        let midpoint = deviations.count / 2
        let firstHalf = Array(deviations.prefix(midpoint))
        let secondHalf = Array(deviations.suffix(from: midpoint))
        let firstAvg = firstHalf.isEmpty ? 0 : firstHalf.reduce(0, +) / Float(firstHalf.count)
        let secondAvg = secondHalf.isEmpty ? 0 : secondHalf.reduce(0, +) / Float(secondHalf.count)

        let trend: PlaneDeviationTrend
        let trendDelta = secondAvg - firstAvg
        let varianceThreshold: Float = 3.0

        if abs(trendDelta) < varianceThreshold {
            let mean = avgDeviation
            let variance = deviations.map { ($0 - mean) * ($0 - mean) }.reduce(0, +) / Float(deviations.count)
            let stdDev = sqrt(variance)
            trend = stdDev > 5.0 ? .erratic : .consistent
        } else if trendDelta > 0 {
            trend = .shallowToSteep
        } else {
            trend = .steepToShallow
        }

        return (avgDeviation, maxDeviation, trend)
    }

    /// Returns the club head position (x, y) in normalized coordinates.
    /// Prefers pose-derived club keypoints, falls back to YOLO detection bounding box.
    private static func getClubHeadPosition(in frame: FrameData) -> (x: Float, y: Float)? {
        if let head = frame.pose?.clubKeypoints?.clubHead {
            return (head.x, head.y)
        }

        if let headComponent = frame.club?.clubHead {
            return (Float(headComponent.boundingBox.midX), Float(headComponent.boundingBox.midY))
        }

        return nil
    }
}
