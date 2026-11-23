// MARK: - StudioMetricsStrip.swift

// FlushedGolf - Swing review workspace numbers strip
//
// Tempo, backswing and downswing time. Tapping it opens What this swing shows when a swing was
// found (stage 6, 18 Nov 2026; until then the old fault report). How
// much of the swing the club was tracked left the strip on 18 Nov 2026 (owner's decision): the
// review says so in a note only when the club was lost for much of the swing.

import FlushedGolfCore
import SwiftUI

// MARK: - StudioMetricsStrip

struct StudioMetricsStrip: View {
    let metrics: SwingMetrics?
    /// The swing found from the club's own motion. Its tempo and times are shown in place of the
    /// pose-based ones in `metrics`, which put impact in the wrong place on three of five range
    /// clips (15 Nov 2026).
    var swing: SwingFinder.Swing?
    let onOpen: (() -> Void)?

    var body: some View {
        Button {
            onOpen?()
        } label: {
            HStack(spacing: 0) {
                cell("TEMPO", value: tempo)
                // With a found swing whose start was not seen there is no backswing time to give
                cell("BACK", value: seconds(swing.map { $0.timedBackswing ?? 0 } ?? metrics?.backswingDuration))
                cell("DOWN", value: seconds(swing?.downswingDuration ?? metrics?.downswingDuration))
                if onOpen != nil {
                    Image(systemName: "chevron.right")
                        .font(.system(.footnote, weight: .bold))
                        .foregroundStyle(AppColors.Studio.textTertiary)
                        .frame(width: 22)
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 10)
            .frame(height: 60)
            .background(AppColors.Studio.surface, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(AppColors.Studio.hairline))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .disabled(onOpen == nil)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
        .accessibilityElement(children: .combine)
        .accessibilityHint(onOpen == nil ? "" : "Opens What this swing shows")
        .accessibilityIdentifier("review.metrics")
    }

    private func cell(_ title: String, value: String?, tint: Color = AppColors.Studio.textPrimary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title)
                .font(.system(.caption2, weight: .bold))
                .tracking(0.6)
                .foregroundStyle(AppColors.Studio.textTertiary)
            Text(value ?? "—")
                .font(.system(.callout, design: .monospaced, weight: .bold))
                .foregroundStyle(value == nil ? AppColors.Studio.textTertiary : tint)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var tempo: String? {
        let ratio = swing.map { Double($0.tempoRatio) } ?? metrics.map { Double($0.tempoRatio) }
        guard let ratio, ratio > 0, ratio.isFinite else { return nil }
        return SwingText.tempo(ratio)
    }

    private func seconds(_ value: TimeInterval?) -> String? {
        guard let value, value > 0, value.isFinite else { return nil }
        return String(format: "%.2fs", value)
    }

    // MARK: Tracked

    /// With a found swing, the tracked share covers takeaway to this long after impact, the same
    /// stretch as `SwingScorecard`
    nonisolated static let trackedTail: TimeInterval = 0.3

    /// Share of analysed frames between address and finish (the whole clip when those are unknown)
    /// whose club head came from the detector, the tracker or optical flow. Interpolated and
    /// Kalman-predicted points are not counted: they are filled in, not seen. This is coverage, not
    /// accuracy: a confidently wrong detection still counts.
    nonisolated static func trackedFraction(frames: [FrameData], markers: [StudioPhaseMarker]) -> Double? {
        trackedFraction(
            frames: frames,
            start: markers.first(where: { $0.phase == .address })?.timestamp,
            end: markers.first(where: { $0.phase == .finish })?.timestamp
        )
    }

    /// The same, between two timestamps (nil: open-ended). Shared with the library's swing previews.
    nonisolated static func trackedFraction(frames: [FrameData], start: TimeInterval?, end: TimeInterval?) -> Double? {
        let start = start ?? -.infinity
        let end = end ?? .infinity
        let window = frames.filter { $0.timestamp >= start && $0.timestamp <= end }
        guard !window.isEmpty else { return nil }
        let measured = window.filter { frame in
            guard let club = frame.club, club.clubHead != nil else { return false }
            switch club.source {
            case .yolo, .motion, .visionTracker, .opticalFlow, .vtOpticalFlow: return true
            case .interpolated, .kalmanPredicted: return false
            }
        }
        return Double(measured.count) / Double(window.count)
    }
}
