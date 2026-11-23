@preconcurrency import AVFoundation
import CoreGraphics
import FlushedGolfCore
import Foundation
import SwiftUI

// MARK: - Frame Access & Overlay Data

extension VideoPlayerViewModel {
    /// The time overlays look their data up at. While playing it runs 50 ms ahead to compensate for
    /// AVPlayer lag; paused or stepping it is the time of the frame on screen. Until 15 Nov 2026 the
    /// 50 ms also applied when paused, which is ten frames of a 240 fps clip.
    var bufferedCurrentTime: TimeInterval {
        let currentTimeSeconds = CMTimeGetSeconds(currentTime)
        return isPlaying ? currentTimeSeconds + 0.050 : currentTimeSeconds
    }

    /// Get keypoints for the current frame based on playback time
    var currentFrameKeypoints: FrameKeypoints? {
        findFrameInCache(timestamp: bufferedCurrentTime)?.pose
    }

    /// Get phase detection for the current frame
    var currentFramePhaseDetection: SwingPhaseDetection? {
        findFrameInCache(timestamp: bufferedCurrentTime)?.phase
    }

    /// Get 3D pose for the current frame
    var currentFrame3D: FrameKeypoints3D? {
        findFrameInCache(timestamp: bufferedCurrentTime)?.pose3D
    }

    /// Get camera intrinsics for the current frame (or default)
    var currentCameraIntrinsics: CameraIntrinsics {
        if let intrinsics = findFrameInCache(timestamp: CMTimeGetSeconds(currentTime))?.cameraIntrinsics {
            return intrinsics
        }

        // Fallback to default iPhone intrinsics based on current video size
        return CameraIntrinsics.defaultiPhone(
            width: Int(videoSize.width),
            height: Int(videoSize.height)
        )
    }

    /// Get club trail (club head positions from first detection through current time)
    /// Shows the full trail from address position through finish for complete visualization.
    /// PERFORMANCE: Cached to avoid recomputing 50x/second during playback
    var clubTrail: [ClubDetection] {
        let currentTimeSeconds = CMTimeGetSeconds(currentTime)

        // Return cached result if time hasn't changed significantly (60fps threshold)
        if abs(currentTimeSeconds - cachedClubTrailTime) < cacheInvalidationThreshold {
            return cachedClubTrail
        }

        // PERFORMANCE: Use cached sorted frames instead of sorting every time
        let frames = sortedFrames

        // Include ALL frames with club detections from the start
        // The trail overlay will color code by phase (green → red → white)
        let framesWithClub = frames.filter { $0.club?.clubHead != nil }

        // Start from the very first club detection (address position)
        let swingStartTime: TimeInterval = framesWithClub.first?.timestamp ?? 0

        // End at the last frame (show full trail through finish)
        // When playing back, cap at current time with a 2-frame lookahead buffer.
        // AVPlayer's periodic time observer lags 1-3 frames behind the displayed frame,
        // so without this buffer the trail visibly trails the video by up to ~80ms.
        let lastFrameTime = framesWithClub.last?.timestamp ?? .infinity
        let frameBuffer = 2.0 / videoFrameRate
        let effectiveEndTime = min(currentTimeSeconds + frameBuffer, lastFrameTime)

        // Collect trail from start through current time
        let trail = frames
            .filter { $0.timestamp >= swingStartTime && $0.timestamp <= effectiveEndTime }
            .compactMap(\.club)

        // Update cache
        cachedClubTrail = trail
        cachedClubTrailTime = currentTimeSeconds

        return trail
    }

    /// Get key phase frames for markers.
    /// PERFORMANCE: Cached with version-based invalidation.
    var keyPhaseFrames: [(phase: SwingPhase, frameIndex: Int, timestamp: TimeInterval)] {
        let currentVersion = frameCache.count
        if keyPhaseFramesCacheVersion == currentVersion {
            return keyPhaseFramesCache
        }

        var keyPhases: [SwingPhase: (frameIndex: Int, timestamp: TimeInterval)] = [:]

        // Find first occurrence of each key phase from cache
        for frame in sortedFrames {
            guard let detection = frame.phase, detection.phase.isKeyPhase else { continue }
            if keyPhases[detection.phase] == nil {
                keyPhases[detection.phase] = (detection.frameIndex, detection.timestamp)
            }
        }

        // The found swing decides address, top and impact. A pose "finish" label is kept only when
        // it comes after that impact.
        if let swing = clubSwing {
            let finish = keyPhases[.finish].flatMap { $0.timestamp > swing.impact.time ? $0 : nil }
            keyPhases = [
                .address: (swing.takeaway.frameIndex, swing.takeaway.time),
                .top: (swing.top.frameIndex, swing.top.time),
                .impact: (swing.impact.frameIndex, swing.impact.time),
            ]
            keyPhases[.finish] = finish
        }

        let result = keyPhases.map { (phase: $0.key, frameIndex: $0.value.frameIndex, timestamp: $0.value.timestamp) }
            .sorted { $0.timestamp < $1.timestamp }

        keyPhaseFramesCache = result
        keyPhaseFramesCacheVersion = currentVersion
        return result
    }

    // MARK: - Head Tracking Data

    // MARK: - Spine Angle Data

    /// Get keypoints at the address frame for spine angle reference
    /// This captures the spine position at setup to persist through playback
    /// Uses sortedFrames for deterministic first-occurrence selection
    var addressFrameKeypoints: FrameKeypoints? {
        let addressFrame = sortedFrames.first { $0.phase?.phase == .address }
        return addressFrame?.pose ?? sortedFrames.first(where: { $0.pose != nil })?.pose
    }

    /// The trail shoulder at the takeaway of the found swing (the right one for a right-handed
    /// golfer), display space [0,1]: the shoulder line of the plane overlay runs through it.
    var addressTrailShoulder: CGPoint? {
        guard let swing = clubSwing, let pose = findFrameInCache(timestamp: swing.takeaway.time)?.pose else { return nil }
        let trail = UserPreferences.shared.handedness == .left ? pose.leftShoulder : pose.rightShoulder
        guard let trail, trail.confidence >= 0.3 else { return nil }
        return CGPoint(x: CGFloat(trail.x), y: CGFloat(trail.y))
    }

    /// The club's grip at address: the middle of the detector's grip positions in the still third
    /// of a second before the takeaway, display space. Stands in for the hands in What this swing
    /// shows when the pose did not find them (stage 6, 18 Nov 2026).
    var addressGrip: CGPoint? {
        guard let swing = clubSwing else { return nil }
        let start = swing.takeaway.time - 0.3
        let grips = cacheManager.sortedClubDetections()
            .filter { $0.timestamp >= start && $0.timestamp <= swing.takeaway.time }
            .compactMap { $0.grip.flatMap { $0.confidence >= 0.3 ? $0.center : nil } }
        guard grips.count >= 3 else { return nil }
        let xs = grips.map(\.x).sorted()
        let ys = grips.map(\.y).sorted()
        return CGPoint(x: xs[xs.count / 2], y: ys[ys.count / 2])
    }

    // MARK: - Trail Cache

    /// Update the pre-processed trail cache.
    /// Called once after analysis data is loaded or re-analyzed.
    ///
    /// Builds the display trail from the pipeline's processed club detections: gated,
    /// inpainted and smoothed by `ClubTrailPostProcessor`, each carrying the detector's own
    /// confidence and source. `ClubTrailProcessor` then bounds the swing range, anchors
    /// impact and fills remaining gaps for rendering.
    ///
    /// With the developer setting "Raw Club Trail" on, the raw Pass 1 observations are drawn
    /// instead, so the detector can be judged without the post-process.
    func updateTrailCache() {
        let stored = cacheManager.sortedClubDetections()
        clubLeaving = ClubInFrame.leaving(during: clubSwing, clubs: stored)
        // No path of a club cut off by the picture: its marks cannot be told from the head's.
        // (The developer's raw trail is drawn whatever was found: it is there to judge the
        // detector by.)
        if let clubLeaving, !clubLeaving.hasPath, !showRawClubTrail {
            fullSmoothedTrail = []
            return
        }
        let processed = stored.compactMap { det -> ClubTrailProcessor.RawDetection? in
            guard let head = det.clubHead else { return nil }
            return ClubTrailProcessor.RawDetection(
                frameIndex: det.frameIndex,
                point: head.center,
                source: det.source,
                confidence: head.confidence
            )
        }

        let rawDetections: [ClubTrailProcessor.RawDetection]
        let drawingRaw: Bool
        if showRawClubTrail, let raw = cacheManager.rawClubObservations, !raw.isEmpty {
            // Caches written before Oct 2026 stored positions only; RawDetection's defaults
            // (.yolo, 1.0) stand in for the unknown source and confidence there.
            rawDetections = raw
                .map { frame, observation in
                    ClubTrailProcessor.RawDetection(
                        frameIndex: frame,
                        point: observation.position,
                        source: observation.source ?? .yolo,
                        confidence: observation.confidence ?? 1.0
                    )
                }
                .sorted { $0.frameIndex < $1.frameIndex }
            drawingRaw = true
        } else {
            rawDetections = processed
            drawingRaw = false
        }

        guard rawDetections.count >= 2 else {
            fullSmoothedTrail = []
            return
        }

        let topIdx = topFrameIndex
        let impactIdx = impactFrameIndex
        let phaseLookup = frameCache
        self.fullSmoothedTrail = Self.trailPoints(
            detections: rawDetections,
            takeawayFrame: takeawayFrameIndex,
            impactFrame: impactIdx,
            analysed: sortedFrames.map { (frameIndex: $0.frameIndex, time: $0.timestamp) },
            fps: videoFrameRate,
            aspect: displayAspectRatio,
            color: { frameIndex in
                self.colorForFrame(frameIndex: frameIndex, topIndex: topIdx, impactIndex: impactIdx, phaseLookup: phaseLookup)
            }
        )

        appDebug(.playback, "🏌️ Trail (\(drawingRaw ? "raw Pass 1" : "processed")): \(rawDetections.count) in → \(fullSmoothedTrail.count) points, range \(rawDetections.first?.frameIndex ?? -1)-\(rawDetections.last?.frameIndex ?? -1)")
    }

    /// Width / height of the video as displayed. Falls back to the recorded resolution, rotated for
    /// the orientation, before the player item has loaded.
    var displayAspectRatio: CGFloat {
        if videoSize.width > 0, videoSize.height > 0 {
            return videoSize.width / videoSize.height
        }
        let storage = swing.resolution
        guard storage.width > 0, storage.height > 0 else { return 1 }
        switch videoOrientation {
        case .landscapeLeft, .landscapeRight:
            return storage.height / storage.width
        case .portrait, .portraitUpsideDown:
            return storage.width / storage.height
        }
    }

    /// The swing found from the club's own motion, when the analysis has one
    var clubSwing: SwingFinder.Swing? {
        cacheManager.clubSwing
    }

    /// When a frame was on screen. Frames are not evenly spaced: the Camera app's 240 fps slow motion
    /// delivers about one frame in seven 8.3 ms after the last instead of 4.2 ms, so a frame index
    /// times 1/fps drifts by up to a dozen frames over a clip. Analysed frames carry their
    /// presentation time; a frame between two of them is placed in proportion.
    func presentationTime(forFrame frameIndex: Int) -> TimeInterval {
        Self.presentationTime(
            forFrame: frameIndex,
            analysed: sortedFrames.map { ($0.frameIndex, $0.timestamp) },
            fps: videoFrameRate
        )
    }

    /// The frame number shown to the golfer: the analysis's own count of the frame on screen.
    /// `currentFrameNumber` is time × average frame rate, which on a clip with uneven frame gaps
    /// runs a frame or more off the analysed frames ("IMPACT · f 3,169" on a swing whose impact
    /// was found at frame 3168, 15 Nov 2026). Falls back to it when nothing is analysed.
    var displayFrameNumber: Int {
        let frames = sortedFrames
        guard !frames.isEmpty else { return currentFrameNumber }
        return Self.frameNumber(
            atTime: currentTime.seconds,
            count: frames.count,
            frameIndex: { frames[$0].frameIndex },
            time: { frames[$0].timestamp },
            fps: videoFrameRate
        ) ?? currentFrameNumber
    }

    /// The analysed frame on screen at `time`, counting on between analysed frames in proportion.
    /// Frames are looked up by position so the caller need not copy them; they must be in time
    /// order. Nil when there are none or the time is not a number.
    nonisolated static func frameNumber(
        atTime time: TimeInterval,
        count: Int,
        frameIndex: (Int) -> Int,
        time frameTime: (Int) -> TimeInterval,
        fps: Double
    ) -> Int? {
        guard count > 0, time.isFinite else { return nil }
        let rate = max(fps, 1)
        // A hair of slack: a time that is a frame's own, less rounding, is that frame
        let now = time + 0.0005
        if now < frameTime(0) { return max(0, frameIndex(0) - Int(((frameTime(0) - now) * rate).rounded(.up))) }
        let last = count - 1
        if now >= frameTime(last) { return frameIndex(last) + Int((now - frameTime(last)) * rate) }
        // Last analysed frame at or before `now`
        var low = 0
        var high = last
        while high - low > 1 {
            let middle = (low + high) / 2
            if frameTime(middle) <= now { low = middle } else { high = middle }
        }
        let span = frameIndex(high) - frameIndex(low)
        guard span > 1, frameTime(high) > frameTime(low) else { return frameIndex(low) }
        let share = (now - frameTime(low)) / (frameTime(high) - frameTime(low))
        return frameIndex(low) + min(span - 1, Int(share * Double(span)))
    }

    /// The club path as the player draws it: cut to the found swing (takeaway to impact, plus the
    /// follow-through ClubTrailProcessor keeps), each point timed to its frame on screen and given
    /// a speed colour. Shared by the review and Compare (stage 5, 18 Nov 2026), so both draw the
    /// same path. Never anchored to a guessed ball position. Where the club head was not seen
    /// (its mark on the picture's border, or not found for a while) the point after is `afterGap`.
    static func trailPoints(
        detections: [ClubTrailProcessor.RawDetection],
        takeawayFrame: Int?,
        impactFrame: Int?,
        analysed: [(frameIndex: Int, time: TimeInterval)],
        fps: Double,
        aspect: CGFloat,
        color: (Int) -> Color
    ) -> [ProcessedTrailPoint] {
        guard detections.count >= 2 else { return [] }
        let trail = ClubTrailProcessor.buildTrail(
            from: detections,
            takeawayFrame: takeawayFrame,
            impactFrame: impactFrame,
            fps: fps,
            impactAnchor: nil
        )
        let times = trail.map { presentationTime(forFrame: $0.frameIndex, analysed: analysed, fps: fps) }
        let speeds = TrailColorScheme.relativeSpeeds(points: trail.map(\.point), times: times, aspect: aspect, afterGap: trail.map(\.afterGap))
        return trail.enumerated().map { index, point in
            ProcessedTrailPoint(
                point: point.point,
                frameIndex: point.frameIndex,
                color: color(point.frameIndex),
                speedColor: TrailColorScheme.relativeSpeedColor(speeds[index]),
                time: times[index],
                source: point.source,
                confidence: point.confidence,
                afterGap: point.afterGap
            )
        }
    }

    /// - Parameter analysed: Analysed frames with their presentation times, in order.
    nonisolated static func presentationTime(
        forFrame frameIndex: Int,
        analysed: [(frameIndex: Int, time: TimeInterval)],
        fps: Double
    ) -> TimeInterval {
        let frameDuration = 1 / max(fps, 1)
        guard let first = analysed.first, let last = analysed.last else { return Double(frameIndex) * frameDuration }
        if frameIndex <= first.frameIndex { return first.time - Double(first.frameIndex - frameIndex) * frameDuration }
        if frameIndex >= last.frameIndex { return last.time + Double(frameIndex - last.frameIndex) * frameDuration }
        // Binary search for the analysed frames either side
        var low = 0
        var high = analysed.count - 1
        while high - low > 1 {
            let middle = (low + high) / 2
            if analysed[middle].frameIndex <= frameIndex { low = middle } else { high = middle }
        }
        let before = analysed[low]
        let after = analysed[high]
        let share = Double(frameIndex - before.frameIndex) / Double(max(after.frameIndex - before.frameIndex, 1))
        return before.time + share * (after.time - before.time)
    }

    private func colorForFrame(
        frameIndex: Int,
        topIndex: Int?,
        impactIndex: Int?,
        phaseLookup: [Int: FrameData]
    ) -> Color {
        // Priority: use the actual detected swing phase for rich phase-specific coloring.
        // Not with a found swing: its top and impact are right where the per-frame labels are not,
        // so the three-colour scheme below (backswing, downswing, follow-through) is used.
        if clubSwing == nil, let phase = phaseLookup[frameIndex]?.phase?.phase {
            return TrailColorScheme.phaseColor(for: phase)
        }

        // Fallback: 3-color scheme when no phase data available
        if let top = topIndex, let impact = impactIndex {
            if frameIndex < top { return TrailColorScheme.phaseColor(for: .toeUp) }
            if frameIndex <= impact { return TrailColorScheme.phaseColor(for: .midDownswing) }
            return TrailColorScheme.phaseColor(for: .followThrough)
        }
        return TrailColorScheme.phaseColor(for: .toeUp)
    }
}
