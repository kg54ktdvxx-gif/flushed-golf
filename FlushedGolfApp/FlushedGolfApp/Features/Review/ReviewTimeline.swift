// MARK: - ReviewTimeline.swift

// FlushedGolf - The review screen's timeline: frames of the swing with takeaway, top, impact
// and finish marked, and their names underneath
//
// R2 of Docs/REDESIGN_PLAN_2026-11-19.md. The scrubbing, the snap to a mark and the marks
// themselves are StudioTimeline's (Studio/StudioTimeline.swift); this is their new look: names in
// sentence case under the strip, at a text style that follows the reader's text size.

import AVFoundation
import FlushedGolfCore
import SwiftUI

extension StudioPhaseMarker {
    /// "Takeaway", "Top", "Impact", "Finish"
    var name: String {
        if isTakeaway { return "Takeaway" }
        return switch phase {
        case .address: "Address"
        case .top: "Top"
        case .impact: "Impact"
        case .finish: "Finish"
        default: phase.displayName
        }
    }

    var reviewTint: Color {
        switch phase {
        case .top: Design.Palette.top
        case .impact: Design.Palette.impact
        default: Design.Palette.secondText
        }
    }
}

struct ReviewTimeline: View {
    let viewModel: VideoPlayerViewModel
    let markers: [StudioPhaseMarker]
    let thumbnails: [UIImage]

    /// Marker the scrub is currently snapped to, so the haptic fires once on arrival
    @State private var snappedMarker: Int?

    /// The names share the strip's width, so they grow with the text size only so far
    @ScaledMetric(relativeTo: .caption2) private var labelScale: CGFloat = 1
    private var cappedLabelScale: CGFloat { min(labelScale, 1.35) }

    static let stripHeight: CGFloat = 44
    private static let snapDistance: CGFloat = 8

    var body: some View {
        VStack(spacing: 2) {
            strip
            if !markers.isEmpty {
                names
            }
        }
    }

    // MARK: Strip

    private var strip: some View {
        GeometryReader { geo in
            let width = geo.size.width
            ZStack(alignment: .leading) {
                frames
                    .clipShape(RoundedRectangle(cornerRadius: Design.Radius.strip, style: .continuous))

                ForEach(markers) { marker in
                    Rectangle()
                        .fill(marker.reviewTint)
                        .frame(width: 2, height: geo.size.height)
                        .offset(x: width * marker.fraction - 1)
                }

                // Playhead; not drawn while the frame on screen is outside what the strip shows
                if let fraction = viewModel.visibleFraction {
                    RoundedRectangle(cornerRadius: Design.Radius.mark)
                        .fill(Design.Palette.playhead)
                        .frame(width: 4, height: geo.size.height + 8)
                        .overlay(RoundedRectangle(cornerRadius: Design.Radius.mark).strokeBorder(Design.Palette.markEdge, lineWidth: 1))
                        .offset(x: width * fraction - 2)
                }
            }
            .frame(height: geo.size.height)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in scrub(to: value.location.x, width: width) }
                    .onEnded { _ in snappedMarker = nil }
            )
        }
        .frame(height: Self.stripHeight)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Timeline")
        .accessibilityValue(currentName)
        .accessibilityIdentifier("review.timeline")
        .accessibilityAdjustableAction { direction in
            Task {
                switch direction {
                case .increment: await viewModel.stepForward()
                case .decrement: await viewModel.stepBackward()
                @unknown default: break
                }
            }
        }
    }

    /// The last mark the playhead has reached, for VoiceOver
    private var currentName: String {
        guard let fraction = viewModel.visibleFraction else { return "" }
        return markers.last(where: { Double($0.fraction) <= fraction + 0.002 })?.name ?? "Before the takeaway"
    }

    @ViewBuilder
    private var frames: some View {
        if thumbnails.isEmpty {
            Design.Palette.raised
        } else {
            HStack(spacing: 0) {
                ForEach(thumbnails.indices, id: \.self) { index in
                    Image(uiImage: thumbnails[index])
                        .resizable()
                        .scaledToFill()
                        .accessibilityHidden(true)
                        // minHeight 0 as well, or a portrait frame reports its own height
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                }
            }
            .background(Design.Palette.raised)
        }
    }

    // MARK: Names

    private var names: some View {
        GeometryReader { geo in
            let centres = StudioTimeline.labelCentres(
                wanted: markers.map { geo.size.width * $0.fraction },
                widths: markers.map { Self.nameWidth($0.name) * cappedLabelScale },
                in: geo.size.width
            )
            ForEach(Array(markers.enumerated()), id: \.element.id) { index, marker in
                Button {
                    jump(to: marker)
                } label: {
                    Text(marker.name)
                        .font(Design.TextStyle.label.weight(marker.phase == .impact ? .semibold : .regular))
                        .foregroundStyle(marker.reviewTint)
                        .lineLimit(1)
                        .fixedSize()
                        .frame(minWidth: Self.nameWidth(marker.name) * cappedLabelScale, minHeight: 26)
                        // A full-size place to tap, reaching below the name; the name stays where it was
                        .frame(minWidth: Design.Space.target, minHeight: Design.Space.target, alignment: .top)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .position(x: centres[index], y: Design.Space.target / 2)
                .accessibilityLabel("Jump to \(marker.name.lowercased())")
            }
        }
        .frame(height: 26)
        .dynamicTypeSize(...DynamicTypeSize.xxLarge)
    }

    /// Room a name takes at the default text size, so two names never sit on each other
    nonisolated static func nameWidth(_ name: String) -> CGFloat {
        CGFloat(name.count) * 6.2 + 10
    }

    // MARK: Actions

    private func scrub(to x: CGFloat, width: CGFloat) {
        guard width > 0 else { return }
        viewModel.pause()

        if let marker = markers.first(where: { abs(width * $0.fraction - x) < Self.snapDistance }) {
            if snappedMarker != marker.id {
                snappedMarker = marker.id
                UISelectionFeedbackGenerator().selectionChanged()
            }
            Task { await viewModel.seek(to: .showingFrame(at: marker.timestamp)) }
            return
        }

        snappedMarker = nil
        let fraction = Double(min(max(x / width, 0), 1))
        Task { await viewModel.seekToVisibleFraction(fraction) }
    }

    private func jump(to marker: StudioPhaseMarker) {
        viewModel.pause()
        UISelectionFeedbackGenerator().selectionChanged()
        Task { await viewModel.seek(to: .showingFrame(at: marker.timestamp)) }
    }
}
