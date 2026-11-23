// MARK: - PipelinePerformanceView.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Debug-only pipeline performance dashboard showing PipelineMetrics
// from the last analyzed swing. Accessible from the playback overlay menu.

#if DEBUG

    import FlushedGolfCore
    import SwiftUI

    // MARK: - PipelinePerformanceView

    /// Debug dashboard displaying PipelineMetrics data from the last analyzed swing.
    /// Shows timing breakdowns, detection rates, and frame inference distribution.
    struct PipelinePerformanceView: View {
        let metrics: PipelineMetrics

        var body: some View {
            ScrollView {
                VStack(spacing: 20) {
                    // Header
                    headerSection

                    // Summary row
                    summaryCard

                    // Pass 1 section
                    pass1Section

                    // Pass 2 section
                    pass2Section

                    // Frame inference histogram
                    inferenceHistogramSection

                    // Club tracking diagnostics (when available)
                    if metrics.clubTrackingDiagnostics != nil {
                        clubTrackingSection
                    }
                }
                .padding(AppSpacing.cardPadding)
            }
            .background(AppColors.backgroundDark)
        }

        // MARK: - Header

        private var headerSection: some View {
            VStack(spacing: 4) {
                HStack(spacing: 8) {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.system(size: 20, weight: .semibold))
                        .foregroundColor(AppColors.flushedPrimary)
                    Text("Pipeline Performance")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundColor(AppColors.textPrimary)
                }

                Text("DEBUG BUILD ONLY")
                    .font(.system(size: 10, weight: .bold, design: .monospaced))
                    .foregroundColor(.orange)
                    .tracking(1.0)
            }
        }

        // MARK: - Summary Card

        private var summaryCard: some View {
            HStack(spacing: 0) {
                summaryStatItem(
                    label: "Total",
                    value: formatDuration(metrics.totalDurationSeconds),
                    icon: "clock"
                )

                verticalDivider

                summaryStatItem(
                    label: "Frames",
                    value: "\(metrics.frameCount)",
                    icon: "film"
                )

                verticalDivider

                summaryStatItem(
                    label: "Pass 1 FPS",
                    value: String(format: "%.1f", metrics.pass1FPS),
                    icon: "speedometer"
                )
            }
            .padding(.vertical, 16)
            .background(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .fill(AppColors.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(AppColors.flushedPrimary.opacity(0.3), lineWidth: 1)
            )
        }

        private func summaryStatItem(label: String, value: String, icon: String) -> some View {
            VStack(spacing: 6) {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .medium))
                    .foregroundColor(AppColors.flushedPrimary)
                Text(value)
                    .font(.system(size: 20, weight: .black, design: .rounded))
                    .foregroundColor(AppColors.textPrimary)
                Text(label)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundColor(AppColors.textTertiary)
            }
            .frame(maxWidth: .infinity)
        }

        private var verticalDivider: some View {
            Rectangle()
                .fill(Color.white.opacity(0.1))
                .frame(width: 1, height: 40)
        }

        // MARK: - Pass 1 Section

        private var pass1Section: some View {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("PASS 1 — FRAME EXTRACTION + INFERENCE")

                // Duration and frame count
                HStack(spacing: 12) {
                    metricPill(
                        label: "Duration",
                        value: formatDuration(metrics.pass1DurationSeconds)
                    )
                    metricPill(
                        label: "Frames",
                        value: "\(metrics.frameCount)"
                    )
                }

                // Inference timing stats
                VStack(alignment: .leading, spacing: 8) {
                    Text("INFERENCE TIMING")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(AppColors.textTertiary)
                        .tracking(0.5)

                    HStack(spacing: 8) {
                        inferenceStatBox(label: "Avg", value: metrics.averageFrameInferenceMs, unit: "ms")
                        inferenceStatBox(label: "P50", value: metrics.p50FrameInferenceMs, unit: "ms")
                        inferenceStatBox(label: "P95", value: metrics.p95FrameInferenceMs, unit: "ms")
                        inferenceStatBox(label: "Max", value: metrics.maxFrameInferenceMs, unit: "ms")
                    }
                }

                // Detection rates
                VStack(alignment: .leading, spacing: 8) {
                    Text("DETECTION RATES")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(AppColors.textTertiary)
                        .tracking(0.5)

                    detectionRateRow(
                        label: "Pose",
                        count: metrics.framesWithPose,
                        total: metrics.frameCount,
                        rate: metrics.poseDetectionRate
                    )
                    detectionRateRow(
                        label: "Club",
                        count: metrics.framesWithClub,
                        total: metrics.frameCount,
                        rate: metrics.clubDetectionRate
                    )
                    detectionRateRow(
                        label: "Phase",
                        count: metrics.framesWithPhase,
                        total: metrics.frameCount,
                        rate: phaseDetectionRate
                    )
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColors.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AppColors.surfaceBorder, lineWidth: 1)
            )
        }

        private var phaseDetectionRate: Double {
            guard metrics.frameCount > 0 else { return 0 }
            return Double(metrics.framesWithPhase) / Double(metrics.frameCount) * 100
        }

        // MARK: - Pass 2 Section

        private var pass2Section: some View {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("PASS 2 — REFINEMENT STAGES")

                metricPill(
                    label: "Total Duration",
                    value: formatDuration(metrics.pass2DurationSeconds)
                )

                VStack(alignment: .leading, spacing: 6) {
                    pass2StageBar(label: "Club Trail", duration: metrics.pass2Stages.clubTrail)
                    pass2StageBar(label: "Phase Refine", duration: metrics.pass2Stages.phaseRefinement)
                    pass2StageBar(label: "Camera View", duration: metrics.pass2Stages.cameraView)
                    pass2StageBar(label: "Biomechanics 3D", duration: metrics.pass2Stages.biomechanics3D)
                    pass2StageBar(label: "Impact Refine", duration: metrics.pass2Stages.impactRefinement)
                    pass2StageBar(label: "Ball Flight", duration: metrics.pass2Stages.ballFlight)
                    pass2StageBar(label: "Shot Outcome", duration: metrics.pass2Stages.shotOutcome)
                    pass2StageBar(label: "Validation", duration: metrics.pass2Stages.validation)
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColors.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AppColors.surfaceBorder, lineWidth: 1)
            )
        }

        // MARK: - Inference Histogram

        private var inferenceHistogramSection: some View {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("FRAME INFERENCE DISTRIBUTION")

                if metrics.frameInferenceDurations.isEmpty {
                    Text("No frame inference data available")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundColor(AppColors.textTertiary)
                } else {
                    let buckets = computeHistogramBuckets()

                    ForEach(Array(buckets.enumerated()), id: \.offset) { _, bucket in
                        histogramRow(bucket: bucket)
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColors.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AppColors.surfaceBorder, lineWidth: 1)
            )
        }

        // MARK: - Club Tracking Diagnostics

        private var clubTrackingSection: some View {
            VStack(alignment: .leading, spacing: 12) {
                sectionHeader("CLUB TRACKING DIAGNOSTICS")

                if let diag = metrics.clubTrackingDiagnostics {
                    // Tier distribution stacked bar
                    tierDistributionBar(diag: diag)

                    // Summary stats
                    HStack(spacing: 8) {
                        inferenceStatBox(label: "YOLO", value: diag.yoloRate, unit: "%")
                        inferenceStatBox(label: "Fallback", value: diag.fallbackRate, unit: "%")
                        inferenceStatBox(label: "Coverage", value: diag.totalCoverage, unit: "%")
                    }

                    // Gap stats
                    VStack(alignment: .leading, spacing: 8) {
                        Text("GAP ANALYSIS")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(AppColors.textTertiary)
                            .tracking(0.5)

                        metricPill(
                            label: "Max Consecutive YOLO Misses",
                            value: "\(diag.maxConsecutiveYoloMisses)"
                        )
                        metricPill(
                            label: "Avg Gap Length",
                            value: String(format: "%.1f", diag.averageGapLength)
                        )
                    }

                    // Per-phase YOLO rates
                    VStack(alignment: .leading, spacing: 8) {
                        Text("PER-PHASE YOLO RATE")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundColor(AppColors.textTertiary)
                            .tracking(0.5)

                        ForEach(SwingPhase.allCases, id: \.rawValue) { phase in
                            if let stats = diag.perPhaseYoloRate[phase.rawValue], stats.total > 0 {
                                phaseYoloRow(phase: phase, stats: stats)
                            }
                        }
                    }

                    // Confidence histogram
                    if !diag.confidenceBuckets.isEmpty {
                        VStack(alignment: .leading, spacing: 8) {
                            Text("CONFIDENCE DISTRIBUTION")
                                .font(.system(size: 9, weight: .bold))
                                .foregroundColor(AppColors.textTertiary)
                                .tracking(0.5)

                            let maxCount = diag.confidenceBuckets.map(\.count).max() ?? 1
                            ForEach(Array(diag.confidenceBuckets.enumerated()), id: \.offset) { _, bucket in
                                confidenceHistogramRow(bucket: bucket, maxCount: maxCount)
                            }
                        }
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(AppColors.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .stroke(AppColors.surfaceBorder, lineWidth: 1)
            )
        }

        private func tierDistributionBar(diag: PipelineMetrics.ClubTrackingDiagnostics) -> some View {
            let total = max(
                1,
                diag.yoloDetections + diag.visionTrackerDetections + diag.opticalFlowDetections + diag.missedFrames
            )

            return VStack(alignment: .leading, spacing: 6) {
                Text("TIER DISTRIBUTION")
                    .font(.system(size: 9, weight: .bold))
                    .foregroundColor(AppColors.textTertiary)
                    .tracking(0.5)

                GeometryReader { geometry in
                    HStack(spacing: 0) {
                        tierSegment(
                            width: geometry.size.width * CGFloat(diag.yoloDetections) / CGFloat(total),
                            color: .green,
                            height: 14
                        )
                        tierSegment(
                            width: geometry.size.width * CGFloat(diag.visionTrackerDetections) / CGFloat(total),
                            color: .yellow,
                            height: 14
                        )
                        tierSegment(
                            width: geometry.size.width * CGFloat(diag.opticalFlowDetections) / CGFloat(total),
                            color: .orange,
                            height: 14
                        )
                        tierSegment(
                            width: geometry.size.width * CGFloat(diag.missedFrames) / CGFloat(total),
                            color: .red.opacity(0.6),
                            height: 14
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                }
                .frame(height: 14)

                // Legend
                HStack(spacing: 12) {
                    tierLegendItem(color: .green, label: "YOLO", count: diag.yoloDetections)
                    tierLegendItem(color: .yellow, label: "Vision", count: diag.visionTrackerDetections)
                    tierLegendItem(color: .orange, label: "Flow", count: diag.opticalFlowDetections)
                    tierLegendItem(color: .red.opacity(0.6), label: "Miss", count: diag.missedFrames)
                }
            }
        }

        private func tierSegment(width: CGFloat, color: Color, height: CGFloat) -> some View {
            Rectangle()
                .fill(color)
                .frame(width: max(0, width), height: height)
        }

        private func tierLegendItem(color: Color, label: String, count: Int) -> some View {
            HStack(spacing: 4) {
                Circle()
                    .fill(color)
                    .frame(width: 6, height: 6)
                Text("\(label) \(count)")
                    .font(.system(size: 9, weight: .medium, design: .monospaced))
                    .foregroundColor(AppColors.textSecondary)
            }
        }

        private func phaseYoloRow(phase: SwingPhase, stats: PipelineMetrics.PhaseDetectionStats) -> some View {
            HStack(spacing: 8) {
                Text(phase.displayName)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(AppColors.textSecondary)
                    .frame(width: 100, alignment: .leading)
                    .lineLimit(1)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.08))

                        RoundedRectangle(cornerRadius: 3)
                            .fill(detectionRateColor(stats.yoloRate))
                            .frame(width: geometry.size.width * CGFloat(min(stats.yoloRate, 100) / 100))
                    }
                }
                .frame(height: 8)

                Text(String(format: "%.0f%%", stats.yoloRate))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(detectionRateColor(stats.yoloRate))
                    .frame(width: 40, alignment: .trailing)

                Text("(\(stats.yoloHits)/\(stats.total))")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(AppColors.textMuted)
                    .frame(width: 50, alignment: .trailing)
            }
            .frame(height: 20)
        }

        private func confidenceHistogramRow(bucket: PipelineMetrics.ConfidenceBucket, maxCount: Int) -> some View {
            HStack(spacing: 8) {
                Text(bucket.rangeLabel)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(AppColors.textSecondary)
                    .frame(width: 75, alignment: .leading)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.05))

                        RoundedRectangle(cornerRadius: 3)
                            .fill(AppColors.flushedPrimary.opacity(0.7))
                            .frame(width: max(
                                2,
                                geometry.size.width * CGFloat(bucket.count) / CGFloat(max(1, maxCount))
                            ))
                    }
                }
                .frame(height: 12)

                Text("\(bucket.count)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(AppColors.textPrimary)
                    .frame(width: 30, alignment: .trailing)
            }
            .frame(height: 18)
        }

        // MARK: - Component Builders

        private func sectionHeader(_ title: String) -> some View {
            Text(title)
                .font(.system(size: 11, weight: .bold))
                .foregroundColor(AppColors.textTertiary)
                .tracking(0.5)
        }

        private func metricPill(label: String, value: String) -> some View {
            HStack(spacing: 6) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(AppColors.textSecondary)
                Spacer()
                Text(value)
                    .font(.system(size: 13, weight: .bold, design: .monospaced))
                    .foregroundColor(AppColors.textPrimary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.white.opacity(0.03))
            )
        }

        private func inferenceStatBox(label: String, value: Double, unit: String) -> some View {
            VStack(spacing: 3) {
                Text(label.uppercased())
                    .font(.system(size: 8, weight: .bold))
                    .foregroundColor(AppColors.textTertiary)
                    .tracking(0.5)
                Text(String(format: "%.1f", value))
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundColor(inferenceTimeColor(value))
                Text(unit)
                    .font(.system(size: 9, weight: .medium))
                    .foregroundColor(AppColors.textMuted)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 8)
            .background(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(inferenceTimeColor(value).opacity(0.08))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .stroke(inferenceTimeColor(value).opacity(0.2), lineWidth: 1)
            )
        }

        private func detectionRateRow(label: String, count: Int, total: Int, rate: Double) -> some View {
            HStack(spacing: 8) {
                Text(label)
                    .font(.system(size: 12, weight: .medium))
                    .foregroundColor(AppColors.textSecondary)
                    .frame(width: 50, alignment: .leading)

                // Progress bar
                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.08))

                        RoundedRectangle(cornerRadius: 3)
                            .fill(detectionRateColor(rate))
                            .frame(width: geometry.size.width * CGFloat(min(rate, 100) / 100))
                    }
                }
                .frame(height: 8)

                Text(String(format: "%.0f%%", rate))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(detectionRateColor(rate))
                    .frame(width: 40, alignment: .trailing)

                Text("(\(count)/\(total))")
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(AppColors.textMuted)
                    .frame(width: 60, alignment: .trailing)
            }
            .frame(height: 20)
        }

        private func pass2StageBar(label: String, duration: Double) -> some View {
            let maxDuration = pass2MaxDuration
            let fraction = maxDuration > 0 ? duration / maxDuration : 0

            return HStack(spacing: 8) {
                Text(label)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundColor(AppColors.textSecondary)
                    .frame(width: 100, alignment: .leading)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.05))

                        RoundedRectangle(cornerRadius: 3)
                            .fill(pass2StageColor(duration))
                            .frame(width: max(2, geometry.size.width * CGFloat(fraction)))
                    }
                }
                .frame(height: 10)

                Text(formatMs(duration))
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(AppColors.textPrimary)
                    .frame(width: 65, alignment: .trailing)
            }
            .frame(height: 20)
        }

        private func histogramRow(bucket: HistogramBucket) -> some View {
            let maxCount = computeHistogramBuckets().map(\.count).max() ?? 1

            return HStack(spacing: 8) {
                Text(bucket.label)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundColor(AppColors.textSecondary)
                    .frame(width: 75, alignment: .leading)

                GeometryReader { geometry in
                    ZStack(alignment: .leading) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.white.opacity(0.05))

                        RoundedRectangle(cornerRadius: 3)
                            .fill(AppColors.flushedPrimary.opacity(0.7))
                            .frame(width: max(
                                2,
                                geometry.size.width * CGFloat(bucket.count) / CGFloat(max(1, maxCount))
                            ))
                    }
                }
                .frame(height: 12)

                Text("\(bucket.count)")
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .foregroundColor(AppColors.textPrimary)
                    .frame(width: 30, alignment: .trailing)
            }
            .frame(height: 18)
        }

        // MARK: - Computation Helpers

        private var pass2MaxDuration: Double {
            let stages = metrics.pass2Stages
            return [
                stages.clubTrail,
                stages.phaseRefinement,
                stages.cameraView,
                stages.biomechanics3D,
                stages.impactRefinement,
                stages.ballFlight,
                stages.shotOutcome,
                stages.validation
            ].max() ?? 0.001
        }

        private struct HistogramBucket {
            let label: String
            let count: Int
        }

        private func computeHistogramBuckets() -> [HistogramBucket] {
            let durationsMs = metrics.frameInferenceDurations.map { $0 * 1000 }
            guard !durationsMs.isEmpty else { return [] }

            // Fixed buckets for meaningful inference time ranges
            let ranges: [(label: String, low: Double, high: Double)] = [
                ("0-10ms", 0, 10),
                ("10-20ms", 10, 20),
                ("20-30ms", 20, 30),
                ("30-50ms", 30, 50),
                ("50-75ms", 50, 75),
                ("75-100ms", 75, 100),
                ("100ms+", 100, .infinity)
            ]

            return ranges.compactMap { range in
                let count = durationsMs.count(where: { $0 >= range.low && $0 < range.high })
                // Only include buckets that have entries
                guard count > 0 else { return nil }
                return HistogramBucket(label: range.label, count: count)
            }
        }

        // MARK: - Formatting Helpers

        private func formatDuration(_ seconds: Double) -> String {
            if seconds < 1.0 {
                String(format: "%.0fms", seconds * 1000)
            } else {
                String(format: "%.2fs", seconds)
            }
        }

        private func formatMs(_ seconds: Double) -> String {
            if seconds < 0.001 {
                "0ms"
            } else if seconds < 1.0 {
                String(format: "%.1fms", seconds * 1000)
            } else {
                String(format: "%.2fs", seconds)
            }
        }

        // MARK: - Color Helpers

        private func inferenceTimeColor(_ ms: Double) -> Color {
            if ms < 20 { return .green }
            if ms < 50 { return .orange }
            return .red
        }

        private func detectionRateColor(_ rate: Double) -> Color {
            if rate >= 80 { return .green }
            if rate >= 50 { return .orange }
            return .red
        }

        private func pass2StageColor(_ duration: Double) -> Color {
            if duration < 0.1 { return AppColors.flushedPrimary }
            if duration < 0.5 { return .orange }
            return .red
        }
    }

    // MARK: - Preview

    private func makePreviewMetrics() -> PipelineMetrics {
        let stages = PipelineMetrics.Pass2StageDurations(
            clubTrail: 0.12,
            phaseRefinement: 0.08,
            cameraView: 0.03,
            biomechanics3D: 0.65,
            impactRefinement: 0.04,
            ballFlight: 0.15,
            shotOutcome: 0.02,
            validation: 0.26
        )

        let phaseRates: [Int: PipelineMetrics.PhaseDetectionStats] = [
            1: PipelineMetrics.PhaseDetectionStats(yoloHits: 10, visionHits: 0, flowHits: 0, misses: 0),
            4: PipelineMetrics.PhaseDetectionStats(yoloHits: 8, visionHits: 2, flowHits: 0, misses: 0),
            5: PipelineMetrics.PhaseDetectionStats(yoloHits: 4, visionHits: 3, flowHits: 2, misses: 3),
            6: PipelineMetrics.PhaseDetectionStats(yoloHits: 5, visionHits: 1, flowHits: 1, misses: 2),
        ]

        let buckets: [PipelineMetrics.ConfidenceBucket] = [
            PipelineMetrics.ConfidenceBucket(rangeLabel: "0.25-0.35", count: 5),
            PipelineMetrics.ConfidenceBucket(rangeLabel: "0.35-0.45", count: 12),
            PipelineMetrics.ConfidenceBucket(rangeLabel: "0.45-0.55", count: 18),
            PipelineMetrics.ConfidenceBucket(rangeLabel: "0.55-0.65", count: 22),
            PipelineMetrics.ConfidenceBucket(rangeLabel: "0.65-0.75", count: 14),
            PipelineMetrics.ConfidenceBucket(rangeLabel: "0.75-0.85", count: 2),
        ]

        let diagnostics = PipelineMetrics.ClubTrackingDiagnostics(
            yoloDetections: 62,
            visionTrackerDetections: 8,
            opticalFlowDetections: 3,
            missedFrames: 12,
            perPhaseYoloRate: phaseRates,
            confidenceBuckets: buckets,
            maxConsecutiveYoloMisses: 5,
            averageGapLength: 2.3
        )

        let durations: [Double] = (0 ..< 85).map { _ in Double.random(in: 0.015 ... 0.045) }

        return PipelineMetrics(
            totalDurationSeconds: 3.45,
            pass1DurationSeconds: 2.1,
            pass2DurationSeconds: 1.35,
            frameCount: 85,
            framesWithPose: 82,
            framesWithClub: 73,
            framesWithPhase: 85,
            frameInferenceDurations: durations,
            pass2Stages: stages,
            clubTrackingDiagnostics: diagnostics
        )
    }

    #Preview {
        PipelinePerformanceView(metrics: makePreviewMetrics())
    }

#endif
