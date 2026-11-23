// MARK: - ClubTrackingEvaluation.swift

// Club-tracking evaluation computed from the in-memory SwingAnalysisResult:
//   - per-phase detection table (bucketed by the FINAL frames[i].phase, not the Pass-1 CNN phase
//     that keys pipelineMetrics.clubTrackingDiagnostics.perPhaseYoloRate)
//   - kinematic motion-streak estimate (speed × exposure) for the top→impact window
//   - shutter/ISO actually used in the top→impact window (from the capture-probe sidecar)
//
// "Detected" = ClubDetectionSource.yolo or .visionTracker. Every other source
// (opticalFlow, vtOpticalFlow, interpolated, kalmanPredicted) is synthesised.
// "Head" = detected AND the processed club still carries a club-head component (the trail
// post-processor strips the head from frames its gate rejected, keeping grip/shaft).
// "Raw" = the detector itself produced a YOLO head observation on that frame, before any gate
// (SwingAnalysisResult.rawClubObservations). Raw > Head in a window means the gate, not the
// detector, is losing frames there.
//
// Windows come from, in order: --impact-frame (an anchor independent of the pipeline's own
// phase labels), the pipeline's final phases, or a ground-truth file.

import CoreGraphics
import FlushedGolfCore
import Foundation

// MARK: - PhaseWindows

/// Frame boundaries for the three evaluation windows.
/// address→top = [addressStart, topStart), top→impact = [topStart, impactStart),
/// impact→finish = [impactStart, end] (inclusive; `end` is the first finish frame or the last frame).
struct PhaseWindows {
    enum Source: String {
        case pipeline
        case groundTruth = "ground-truth"
        case impactAnchor = "impact-anchor"
    }

    /// Window geometry around an impact anchor: top→impact spans this long before impact.
    /// 0.30 s covers amateur downswings (tour players are ~0.25 s). Stated here because the
    /// windows then no longer depend on the pipeline's own phase labels.
    static let anchorDownswingSeconds = 0.30
    /// impact→finish spans this long after impact.
    static let anchorFollowThroughSeconds = 0.50

    let addressStart: Int
    let topStart: Int
    let impactStart: Int
    let end: Int
    let source: Source
    /// For `.impactAnchor`: how the anchor frame was chosen (explicit or peak raw head speed).
    var anchorNote: String?

    /// Half-open frame range for a window; `nil` for `.total`, which has no bounds.
    func range(for window: PhaseWindow) -> Range<Int>? {
        switch window {
        case .addressToTop: addressStart ..< topStart
        case .topToImpact: topStart ..< impactStart
        case .impactToFinish: impactStart ..< (end + 1)
        case .total: nil
        }
    }

    var description: String {
        let base = "address \(addressStart) \u{2192} top \(topStart) \u{2192} impact \(impactStart) \u{2192} end \(end)"
        if let anchorNote { return base + "; " + anchorNote }
        return base
    }

    /// Windows around an impact frame chosen independently of the pipeline's phase labels:
    /// top→impact = the `anchorDownswingSeconds` before impact, impact→finish = the
    /// `anchorFollowThroughSeconds` after it (clamped to the processed frames).
    static func fromImpactAnchor(impactFrame: Int, frames: [Int: FrameData], frameRate: Double, note: String) -> PhaseWindows? {
        let sorted = frames.keys.sorted()
        guard let first = sorted.first, let last = sorted.last, frameRate > 0,
              impactFrame > first, impactFrame <= last else { return nil }
        let downswing = Int((anchorDownswingSeconds * frameRate).rounded())
        let follow = Int((anchorFollowThroughSeconds * frameRate).rounded())
        let topStart = max(first + 1, impactFrame - downswing)
        let end = min(last, impactFrame + follow)
        return PhaseWindows(addressStart: first, topStart: topStart, impactStart: impactFrame, end: end, source: .impactAnchor, anchorNote: note)
    }

    /// Impact frame from the raw detector track alone: **the lowest club-head position reached
    /// within 0.15 s after fast motion**, where "fast" is at least 40% of the clip's peak
    /// smoothed speed. Impact is the one moment that is both low and fast; address is low but
    /// still, and the backswing and follow-through are fast but high.
    ///
    /// Why not simply the speed peak: on the owner's indoor iron clips (1 Nov 2026) the
    /// downswing detections have confidence 0.2–0.5 and jitter, so the speed peak fell in the
    /// backswing or takeaway on all four clips, 60–180 frames from impact. The lowest-point rule
    /// picked 716 on clip 1 (visible impact 712–716) and 562 on the 2019 clip (impact ≈ 557).
    ///
    /// Inputs: YOLO observations with confidence ≥ 0.3 (the gate's own fast-phase threshold;
    /// 0.5 excluded most indoor downswing frames) on frames at most 2 apart. Speeds use a
    /// 5-sample median so one wrong position (two spiking pairs) cannot define the peak.
    /// Returns nil when fewer than 10 usable pairs exist.
    static func impactFrameFromRawObservations(_ raw: [Int: RawClubObservation]?, frameRate: Double) -> (frame: Int, speedNormPerSecond: Double)? {
        guard let raw, frameRate > 0 else { return nil }
        let keys = raw.keys.sorted()
        var samples: [(frame: Int, time: Double, speed: Double, y: Double)] = []
        for (a, b) in zip(keys, keys.dropFirst()) where b - a <= 2 {
            guard let oa = raw[a], let ob = raw[b],
                  oa.source == .yolo, ob.source == .yolo,
                  (oa.confidence ?? 0) >= 0.3, (ob.confidence ?? 0) >= 0.3 else { continue }
            let tb = ob.timestamp ?? Double(b) / frameRate
            var dt = tb - (oa.timestamp ?? Double(a) / frameRate)
            if dt <= 0 { dt = Double(b - a) / frameRate }
            let dx = Double(ob.position.x - oa.position.x)
            let dy = Double(ob.position.y - oa.position.y)
            samples.append((b, tb, (dx * dx + dy * dy).squareRoot() / dt, Double(ob.position.y)))
        }
        guard samples.count >= 10 else { return nil }
        var smoothed = [Double](repeating: 0, count: samples.count)
        for i in samples.indices {
            let lo = max(0, i - 2), hi = min(samples.count - 1, i + 2)
            smoothed[i] = (lo ... hi).map { samples[$0].speed }.sorted()[(hi - lo) / 2]
        }
        guard let peak = smoothed.max(), peak > 0 else { return nil }
        let fastThreshold = 0.40 * peak
        let afterFastSeconds = 0.15
        var lastFastTime: Double?
        var best: (frame: Int, speed: Double, y: Double)?
        for i in samples.indices {
            if smoothed[i] >= fastThreshold { lastFastTime = samples[i].time }
            guard let lastFastTime, samples[i].time - lastFastTime <= afterFastSeconds else { continue }
            if best == nil || samples[i].y > best!.y { best = (samples[i].frame, smoothed[i], samples[i].y) }
        }
        return best.map { (frame: $0.frame, speedNormPerSecond: $0.speed) }
    }

    /// Derive windows from the final per-frame phases. Requires a `top` frame and an `impact`
    /// frame after it; otherwise returns nil (caller falls back to ground truth or "unphased").
    static func fromPipeline(frames: [Int: FrameData]) -> PhaseWindows? {
        let sorted = frames.keys.sorted()
        guard let first = sorted.first, let last = sorted.last else { return nil }

        func firstFrame(where predicate: (SwingPhase) -> Bool, after lowerBound: Int? = nil) -> Int? {
            sorted.first { index in
                guard let phase = frames[index]?.phase?.phase else { return false }
                if let lowerBound, index <= lowerBound { return false }
                return predicate(phase)
            }
        }

        guard let topStart = firstFrame(where: { $0 == .top }),
              let impactStart = firstFrame(where: { $0 == .impact }, after: topStart) else {
            return nil
        }
        let addressStart = firstFrame(where: { $0 == .address })
            ?? firstFrame(where: { $0 != .background })
            ?? first
        guard addressStart <= topStart else { return nil }
        let end = firstFrame(where: { $0 == .finish }, after: impactStart) ?? last

        return PhaseWindows(addressStart: addressStart, topStart: topStart, impactStart: impactStart, end: end, source: .pipeline)
    }
}

// MARK: - PhaseWindow

enum PhaseWindow: CaseIterable {
    case addressToTop
    case topToImpact
    case impactToFinish
    case total

    var label: String {
        switch self {
        case .addressToTop: "address\u{2192}top"
        case .topToImpact: "top\u{2192}impact"
        case .impactToFinish: "impact\u{2192}finish"
        case .total: "total"
        }
    }

    /// CSV-safe identifier.
    var csvKey: String {
        switch self {
        case .addressToTop: "address_top"
        case .topToImpact: "top_impact"
        case .impactToFinish: "impact_finish"
        case .total: "total"
        }
    }
}

// MARK: - ClubFrameObservation

/// Per-frame club summary extracted once from FrameData.
struct ClubFrameObservation {
    let frameIndex: Int
    let timestamp: TimeInterval
    let source: ClubDetectionSource?
    /// Club head centre in display-normalised [0,1] coordinates.
    let headCenter: CGPoint?
    let headConfidence: Float?
    /// The detector's own YOLO head observation for this frame, before the trail gate.
    let rawYoloHead: CGPoint?
    let rawYoloConfidence: Float?

    /// yolo, visionTracker or motion (seen in the picture's change). Everything else (or no club) is not a detection.
    var isDetected: Bool {
        switch source {
        case .yolo, .visionTracker, .motion: true
        case .opticalFlow, .vtOpticalFlow, .interpolated, .kalmanPredicted, nil: false
        }
    }

    var isSynthesised: Bool {
        source != nil && !isDetected
    }

    /// Detected and the processed club still has its head (the gate did not strip it).
    var isHeadKept: Bool { isDetected && headCenter != nil }

    /// The detector produced a YOLO head on this frame, whatever happened to it afterwards.
    var hasRawYoloHead: Bool { rawYoloHead != nil }

    static func extract(from frames: [Int: FrameData], raw: [Int: RawClubObservation]? = nil) -> [ClubFrameObservation] {
        frames.keys.sorted().compactMap { index -> ClubFrameObservation? in
            guard let frame = frames[index] else { return nil }
            let club = frame.club
            let head = club?.clubHead
            // Confidence of the frame's detection: the head when present, else the best component.
            let confidence = head?.confidence ?? club?.components.map(\.confidence).max()
            let rawObservation = raw?[index]
            let rawIsYolo = rawObservation?.source == .yolo
            return ClubFrameObservation(
                frameIndex: index,
                timestamp: frame.timestamp,
                source: club?.source,
                headCenter: head?.center,
                headConfidence: confidence,
                rawYoloHead: rawIsYolo ? rawObservation?.position : nil,
                rawYoloConfidence: rawIsYolo ? rawObservation?.confidence : nil
            )
        }
    }
}

// MARK: - WindowStats

struct WindowStats {
    let window: PhaseWindow
    let frames: Int
    let detected: Int
    /// Detected frames whose processed club still has a head component.
    let headKept: Int
    /// Frames with a raw YOLO head observation (detector output before the gate).
    let rawYolo: Int
    let synthesised: Int
    /// Frames with no club at all.
    let none: Int
    /// Longest run of consecutive non-detected frames, measured as a frame-index span.
    let longestGapFrames: Int
    let longestGapMs: Double
    let meanDetectedConfidence: Double?

    var rate: Double {
        frames > 0 ? Double(detected) / Double(frames) : 0
    }

    var headRate: Double {
        frames > 0 ? Double(headKept) / Double(frames) : 0
    }

    var rawRate: Double {
        frames > 0 ? Double(rawYolo) / Double(frames) : 0
    }

    static func compute(
        window: PhaseWindow,
        observations: [ClubFrameObservation],
        frameRate: Double
    ) -> WindowStats {
        var detected = 0
        var headKept = 0
        var rawYolo = 0
        var synthesised = 0
        var none = 0
        var confidenceSum = 0.0
        var longestGap = 0
        var gapStart: Int?

        for obs in observations {
            if obs.isHeadKept { headKept += 1 }
            if obs.hasRawYoloHead { rawYolo += 1 }
            if obs.isDetected {
                detected += 1
                if let c = obs.headConfidence { confidenceSum += Double(c) }
                if let start = gapStart {
                    longestGap = max(longestGap, obs.frameIndex - start)
                    gapStart = nil
                }
            } else {
                if obs.isSynthesised { synthesised += 1 } else { none += 1 }
                if gapStart == nil { gapStart = obs.frameIndex }
            }
        }
        if let start = gapStart, let lastIndex = observations.last?.frameIndex {
            longestGap = max(longestGap, lastIndex - start + 1)
        }

        let ms = frameRate > 0 ? Double(longestGap) * 1000.0 / frameRate : 0
        return WindowStats(
            window: window,
            frames: observations.count,
            detected: detected,
            headKept: headKept,
            rawYolo: rawYolo,
            synthesised: synthesised,
            none: none,
            longestGapFrames: longestGap,
            longestGapMs: ms,
            meanDetectedConfidence: detected > 0 ? confidenceSum / Double(detected) : nil
        )
    }
}

// MARK: - StreakStats

/// Kinematic motion-streak estimate: streak_px = speed_px_per_s × exposureDuration.
/// Speed comes from pairs of ADJACENT detected frames (index difference 1) so gaps that were
/// filled by synthesis do not smear the estimate. Exposure per frame comes from the sidecar
/// sample nearest in time, else the sidecar's requestedShutter, else an explicit --shutter.
struct StreakStats {
    enum ExposureSource: CustomStringConvertible {
        case sidecarSamples(count: Int)
        case requestedShutter(Double)
        case override(Double)
        case none

        var description: String {
            switch self {
            case let .sidecarSamples(count): "sidecar exposure samples (\(count))"
            case let .requestedShutter(s): "sidecar requestedShutter \(formatShutter(s))"
            case let .override(s): "--shutter \(formatShutter(s))"
            case .none: "n/a (no sidecar, no --shutter)"
            }
        }
    }

    let windowLabel: String
    let pairCount: Int
    let medianSpeedPxPerS: Double?
    let p90SpeedPxPerS: Double?
    let medianStreakPx: Double?
    let p90StreakPx: Double?
    let exposureSource: ExposureSource

    static func compute(
        windowLabel: String,
        observations: [ClubFrameObservation],
        displayWidth: Int,
        displayHeight: Int,
        frameRate: Double,
        sidecar: CaptureProbeSidecar?,
        shutterOverride: Double?
    ) -> StreakStats {
        let detected = observations.filter { $0.isDetected && $0.headCenter != nil }
        var speeds: [Double] = []
        var streaks: [Double] = []

        // Exposure resolution order: per-frame sidecar sample → requestedShutter → override.
        let hasSamples = (sidecar?.exposureSamples?.isEmpty == false)
        let fixedExposure: Double? = sidecar?.requestedExposureSeconds ?? shutterOverride
        let exposureSource: ExposureSource = if hasSamples, let n = sidecar?.exposureSamples?.count {
            .sidecarSamples(count: n)
        } else if let s = sidecar?.requestedExposureSeconds {
            .requestedShutter(s)
        } else if let s = shutterOverride {
            .override(s)
        } else {
            .none
        }

        for (previous, current) in zip(detected, detected.dropFirst()) where current.frameIndex - previous.frameIndex == 1 {
            guard let a = previous.headCenter, let b = current.headCenter else { continue }
            var dt = current.timestamp - previous.timestamp
            if dt <= 0 { dt = frameRate > 0 ? 1.0 / frameRate : 0 }
            guard dt > 0 else { continue }

            let dx = (b.x - a.x) * CGFloat(displayWidth)
            let dy = (b.y - a.y) * CGFloat(displayHeight)
            let speed = Double((dx * dx + dy * dy).squareRoot()) / dt
            speeds.append(speed)

            let exposure: Double? = if hasSamples {
                sidecar?.nearestSample(to: current.timestamp)?.exposureDuration
            } else {
                fixedExposure
            }
            if let exposure {
                streaks.append(speed * exposure)
            }
        }

        return StreakStats(
            windowLabel: windowLabel,
            pairCount: speeds.count,
            medianSpeedPxPerS: median(speeds),
            p90SpeedPxPerS: percentile(speeds, 0.90),
            medianStreakPx: median(streaks),
            p90StreakPx: percentile(streaks, 0.90),
            exposureSource: exposureSource
        )
    }
}

// MARK: - ExposureSummary

/// Shutter/ISO the camera actually used inside a window, from sidecar exposure samples.
struct ExposureSummary {
    let sampleCount: Int
    let minExposure: Double
    let maxExposure: Double
    let minISO: Float
    let maxISO: Float
    let meanISO: Double

    static func compute(sidecar: CaptureProbeSidecar, start: Double, end: Double) -> ExposureSummary? {
        let samples = sidecar.samples(in: start, end)
        guard !samples.isEmpty else { return nil }
        let exposures = samples.map(\.exposureDuration)
        let isos = samples.map(\.iso)
        return ExposureSummary(
            sampleCount: samples.count,
            minExposure: exposures.min() ?? 0,
            maxExposure: exposures.max() ?? 0,
            minISO: isos.min() ?? 0,
            maxISO: isos.max() ?? 0,
            meanISO: isos.reduce(0.0) { $0 + Double($1) } / Double(isos.count)
        )
    }

    var shutterText: String {
        if abs(minExposure - maxExposure) < 1e-6 {
            return formatShutter(minExposure)
        }
        return "\(formatShutter(maxExposure))\u{2013}\(formatShutter(minExposure))"
    }

    var isoText: String {
        if abs(minISO - maxISO) < 0.5 {
            return String(format: "ISO %.0f", meanISO)
        }
        return String(format: "ISO %.0f\u{2013}%.0f (mean %.0f)", minISO, maxISO, meanISO)
    }
}

// MARK: - ClubTrackingEvaluation

struct ClubTrackingEvaluation {
    let clipName: String
    let frameRate: Double
    let displayWidth: Int
    let displayHeight: Int
    /// nil → unphased (no usable top/impact in the pipeline output or the ground truth).
    let windows: PhaseWindows?
    /// Stats for the three windows (empty when unphased) followed by the total.
    let windowStats: [WindowStats]
    let totalStats: WindowStats
    let streak: StreakStats
    let sidecar: CaptureProbeSidecar?
    /// Why the sidecar is missing/unusable, when it is.
    let sidecarNote: String?
    let exposureInWindow: ExposureSummary?

    func stats(for window: PhaseWindow) -> WindowStats? {
        if window == .total { return totalStats }
        return windowStats.first { $0.window == window }
    }

    /// Shutter text for summary rows: sidecar samples in the window → requestedShutter → override → n/a.
    var shutterLabel: String {
        if let exposureInWindow { return exposureInWindow.shutterText }
        if let s = sidecar?.requestedShutter { return s }
        switch streak.exposureSource {
        case let .override(s): return formatShutter(s)
        default: return "n/a"
        }
    }

    /// `--impact-frame <n>` or `--impact-frame auto`.
    enum ImpactAnchor {
        case explicit(Int)
        case auto
    }

    static func build(
        clipName: String,
        result: SwingAnalysisResult,
        meta: VideoMeta,
        sidecar: CaptureProbeSidecar?,
        sidecarNote: String?,
        groundTruth: ClubHeadGroundTruth?,
        shutterOverride: Double?,
        impactAnchor: ImpactAnchor? = nil
    ) -> ClubTrackingEvaluation {
        let observations = ClubFrameObservation.extract(from: result.frames, raw: result.rawClubObservations)
        let lastFrame = observations.last?.frameIndex ?? 0

        var anchoredWindows: PhaseWindows?
        switch impactAnchor {
        case let .explicit(frame):
            anchoredWindows = PhaseWindows.fromImpactAnchor(
                impactFrame: frame, frames: result.frames, frameRate: meta.frameRate,
                note: "anchor --impact-frame \(frame), top = impact \u{2212} \(PhaseWindows.anchorDownswingSeconds)s"
            )
            if anchoredWindows == nil { writeStderr("--impact-frame \(frame) is outside the processed frames; falling back to pipeline phases") }
        case .auto:
            if let peak = PhaseWindows.impactFrameFromRawObservations(result.rawClubObservations, frameRate: meta.frameRate) {
                // Verified 1 Nov 2026: right on two clean outdoor-style clips (2019 driver: 563 vs ≈557;
                // indoor clip 1: 700 vs ≈714), wrong on three indoor clips whose downswing detections
                // jitter (picked the takeaway, a 58 norm/s glitch run, and the finish). A speed outside
                // 3–30 norm/s at the chosen frame was the tell in all three.
                if peak.speedNormPerSecond < 3 || peak.speedNormPerSecond > 30 {
                    writeStderr(
                        "--impact-frame auto chose frame \(peak.frame) at \(String(format: "%.1f", peak.speedNormPerSecond)) norm/s, outside the 3–30 range seen at real impact; check it on a contact sheet (Scripts/dump_frames.swift) and pass --impact-frame <n> if it is wrong"
                    )
                }
                anchoredWindows = PhaseWindows.fromImpactAnchor(
                    impactFrame: peak.frame, frames: result.frames, frameRate: meta.frameRate,
                    note: "anchor auto = lowest raw YOLO head within 0.15 s after fast motion, frame \(peak.frame) (\(String(format: "%.1f", peak.speedNormPerSecond)) norm/s), top = impact \u{2212} \(PhaseWindows.anchorDownswingSeconds)s"
                )
            } else {
                writeStderr("--impact-frame auto: too few consecutive raw YOLO head observations; falling back to pipeline phases")
            }
        case nil:
            break
        }

        let windows = anchoredWindows
            ?? PhaseWindows.fromPipeline(frames: result.frames)
            ?? groundTruth?.phaseWindows(lastFrame: lastFrame)

        var windowStats: [WindowStats] = []
        if let windows {
            for window in [PhaseWindow.addressToTop, .topToImpact, .impactToFinish] {
                guard let range = windows.range(for: window) else { continue }
                let subset = observations.filter { range.contains($0.frameIndex) }
                windowStats.append(WindowStats.compute(window: window, observations: subset, frameRate: meta.frameRate))
            }
        }
        let totalStats = WindowStats.compute(window: .total, observations: observations, frameRate: meta.frameRate)

        // Streak window: top→impact when phased, else the whole clip (labelled as such).
        let streakObservations: [ClubFrameObservation]
        let streakLabel: String
        if let windows, let range = windows.range(for: .topToImpact) {
            streakObservations = observations.filter { range.contains($0.frameIndex) }
            streakLabel = PhaseWindow.topToImpact.label
        } else {
            streakObservations = observations
            streakLabel = "all frames (unphased)"
        }
        let streak = StreakStats.compute(
            windowLabel: streakLabel,
            observations: streakObservations,
            displayWidth: meta.displayWidth,
            displayHeight: meta.displayHeight,
            frameRate: meta.frameRate,
            sidecar: sidecar,
            shutterOverride: shutterOverride
        )

        var exposureInWindow: ExposureSummary?
        if let sidecar, let first = streakObservations.first, let last = streakObservations.last {
            exposureInWindow = ExposureSummary.compute(sidecar: sidecar, start: first.timestamp, end: last.timestamp)
        }

        return ClubTrackingEvaluation(
            clipName: clipName,
            frameRate: meta.frameRate,
            displayWidth: meta.displayWidth,
            displayHeight: meta.displayHeight,
            windows: windows,
            windowStats: windowStats,
            totalStats: totalStats,
            streak: streak,
            sidecar: sidecar,
            sidecarNote: sidecarNote,
            exposureInWindow: exposureInWindow
        )
    }
}

// MARK: - Printing

private func pad(_ text: String, _ width: Int, left: Bool = false) -> String {
    let count = text.count
    if count >= width { return text }
    let padding = String(repeating: " ", count: width - count)
    return left ? text + padding : padding + text
}

private func fmtPercent(_ value: Double) -> String {
    String(format: "%.1f%%", value * 100)
}

private func fmtConfidence(_ value: Double?) -> String {
    value.map { String(format: "%.2f", $0) } ?? "n/a"
}

private func fmtGap(_ stats: WindowStats) -> String {
    "\(stats.longestGapFrames) fr / \(Int(stats.longestGapMs.rounded())) ms"
}

private func fmtPx(_ value: Double?) -> String {
    value.map { String(format: "%.1f", $0) } ?? "n/a"
}

func printClubDetectionByPhase(_ evaluation: ClubTrackingEvaluation) {
    print("\n\u{2500}\u{2500} Club Detection by Phase \u{2500}\u{2500}")
    if let windows = evaluation.windows {
        print("Windows: \(windows.source.rawValue) phases (\(windows.description))")
    } else {
        print("Windows: unphased (no top/impact in pipeline phases; pass --ground-truth <gt.json> for annotated transitions)")
    }

    let header = pad("Window", 16, left: true) + pad("Frames", 8) + pad("Detected", 10) + pad("Synth", 7)
        + pad("None", 6) + pad("Rate", 8) + pad("Head", 8) + pad("Raw", 8) + pad("Longest gap", 18) + pad("Mean conf", 11)
    print(header)

    let rows = evaluation.windowStats + [evaluation.totalStats]
    for stats in rows {
        let line = pad(stats.window.label, 16, left: true)
            + pad("\(stats.frames)", 8)
            + pad("\(stats.detected)", 10)
            + pad("\(stats.synthesised)", 7)
            + pad("\(stats.none)", 6)
            + pad(fmtPercent(stats.rate), 8)
            + pad(fmtPercent(stats.headRate), 8)
            + pad(fmtPercent(stats.rawRate), 8)
            + pad(fmtGap(stats), 18)
            + pad(fmtConfidence(stats.meanDetectedConfidence), 11)
        print(line)
    }
    print("Detected = yolo + visionTracker; Synth = opticalFlow/vtOpticalFlow/interpolated/kalmanPredicted; None = no club")
    print("Head = detected and the processed club kept its head (gate accepted); Raw = YOLO head observed before the gate")

    // Streak estimate
    let streak = evaluation.streak
    print("\nMotion streak (\(streak.windowLabel)), \(evaluation.displayWidth)x\(evaluation.displayHeight) display px:")
    print("  Adjacent detected pairs: \(streak.pairCount)")
    if streak.pairCount > 0 {
        print(
            "  Head speed px/s:         median \(fmtPx(streak.medianSpeedPxPerS)), p90 \(fmtPx(streak.p90SpeedPxPerS))"
        )
    }
    print("  Exposure source:         \(streak.exposureSource)")
    if streak.medianStreakPx != nil {
        print("  Streak px:               median \(fmtPx(streak.medianStreakPx)), p90 \(fmtPx(streak.p90StreakPx))")
    } else {
        print("  Streak px:               n/a")
    }

    // Shutter / ISO in window
    if let sidecar = evaluation.sidecar {
        var parts: [String] = []
        if let summary = evaluation.exposureInWindow {
            parts.append("shutter \(summary.shutterText), \(summary.isoText) (\(summary.sampleCount) samples)")
        } else if let requested = sidecar.requestedShutter {
            parts.append("requested shutter \(requested) (no exposure samples)")
        }
        if let requested = sidecar.requestedShutter, let accepted = sidecar.shutterPriorityAccepted {
            parts.append("requested \(requested), shutter priority \(accepted ? "accepted" : "REJECTED")")
        }
        if let thermal = sidecar.thermalStateAtStart { parts.append("thermal \(thermal)") }
        if let device = sidecar.deviceModel { parts.append(device) }
        print("Capture (\(streak.windowLabel)): " + parts.joined(separator: "; "))
    } else if let note = evaluation.sidecarNote {
        print("Capture: \(note)")
    }
}

// MARK: - Compare

func printComparison(_ a: ClubTrackingEvaluation, _ b: ClubTrackingEvaluation) {
    print("\n\u{2550}\u{2550}\u{2550} Club Detection by Phase: A vs B \u{2550}\u{2550}\u{2550}")
    print("A: \(a.clipName) (\(Int(a.frameRate)) fps, \(a.displayWidth)x\(a.displayHeight), windows: \(a.windows?.source.rawValue ?? "unphased"))")
    print("B: \(b.clipName) (\(Int(b.frameRate)) fps, \(b.displayWidth)x\(b.displayHeight), windows: \(b.windows?.source.rawValue ?? "unphased"))")
    if let wa = a.windows { print("   A windows: \(wa.description)") }
    if let wb = b.windows { print("   B windows: \(wb.description)") }

    func delta(_ x: Double?, _ y: Double?, format: String, suffix: String = "") -> String {
        guard let x, let y else { return "n/a" }
        let d = y - x
        return (d >= 0 ? "+" : "") + String(format: format, d) + suffix
    }

    let header = pad("Window", 16, left: true)
        + pad("Frames A/B", 14)
        + pad("Rate A", 9) + pad("Rate B", 9) + pad("\u{0394}", 9)
        + pad("Gap ms A", 10) + pad("Gap ms B", 10) + pad("\u{0394}", 8)
        + pad("Conf A", 8) + pad("Conf B", 8) + pad("\u{0394}", 7)
    print(header)

    for window in PhaseWindow.allCases {
        let sa = a.stats(for: window)
        let sb = b.stats(for: window)
        if sa == nil, sb == nil { continue }
        let rateA = sa.map(\.rate)
        let rateB = sb.map(\.rate)
        let gapA = sa.map(\.longestGapMs)
        let gapB = sb.map(\.longestGapMs)
        let confA = sa?.meanDetectedConfidence
        let confB = sb?.meanDetectedConfidence

        let line = pad(window.label, 16, left: true)
            + pad("\(sa.map { "\($0.frames)" } ?? "-")/\(sb.map { "\($0.frames)" } ?? "-")", 14)
            + pad(rateA.map(fmtPercent) ?? "n/a", 9)
            + pad(rateB.map(fmtPercent) ?? "n/a", 9)
            + pad(delta(rateA.map { $0 * 100 }, rateB.map { $0 * 100 }, format: "%.1f", suffix: "pp"), 9)
            + pad(gapA.map { "\(Int($0.rounded()))" } ?? "n/a", 10)
            + pad(gapB.map { "\(Int($0.rounded()))" } ?? "n/a", 10)
            + pad(delta(gapA, gapB, format: "%.0f"), 8)
            + pad(fmtConfidence(confA), 8)
            + pad(fmtConfidence(confB), 8)
            + pad(delta(confA, confB, format: "%.2f"), 7)
        print(line)
    }

    print("\nStreak (\(a.streak.windowLabel) / \(b.streak.windowLabel)):")
    print(
        "  Median speed px/s:  A \(fmtPx(a.streak.medianSpeedPxPerS))  B \(fmtPx(b.streak.medianSpeedPxPerS))  \u{0394} \(delta(a.streak.medianSpeedPxPerS, b.streak.medianSpeedPxPerS, format: "%.1f"))"
    )
    print(
        "  Median streak px:   A \(fmtPx(a.streak.medianStreakPx))  B \(fmtPx(b.streak.medianStreakPx))  \u{0394} \(delta(a.streak.medianStreakPx, b.streak.medianStreakPx, format: "%.1f"))"
    )
    print(
        "  p90 streak px:      A \(fmtPx(a.streak.p90StreakPx))  B \(fmtPx(b.streak.p90StreakPx))  \u{0394} \(delta(a.streak.p90StreakPx, b.streak.p90StreakPx, format: "%.1f"))"
    )
    print("  Shutter:            A \(a.shutterLabel)  B \(b.shutterLabel)")
}

// MARK: - Statistics helpers

func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let mid = sorted.count / 2
    if sorted.count.isMultiple(of: 2) {
        return (sorted[mid - 1] + sorted[mid]) / 2
    }
    return sorted[mid]
}

/// Nearest-rank percentile (p in 0...1).
func percentile(_ values: [Double], _ p: Double) -> Double? {
    guard !values.isEmpty else { return nil }
    let sorted = values.sorted()
    let rank = Int((p * Double(sorted.count)).rounded(.up))
    let index = min(max(rank - 1, 0), sorted.count - 1)
    return sorted[index]
}
