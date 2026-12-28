// MARK: - CompareView.swift

// FlushedGolf - Compare two swings
//
// Side by side or overlaid, lined up at impact so the two swings move together through the
// moment that matters. One timeline and one set of frame-step buttons drive both clips. The
// old Compare route was a view model with no view (Docs/RESTART_REVIEW.md §2); side-by-side
// compare is table stakes in the competitor research (COMPETITOR_PARITY_2026-10.md §3a).
//
// Rebuilt on the design system in R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn in R3 ("Compare
// and share"): back, the two layouts and Change at the top; the two swings; and a panel at the
// foot with the timeline, how they are lined up, and each swing's tempo and timing in its own
// colour. The playing of the two clips is CompareModel.swift, unchanged.

import AVFoundation
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - CompareView

/// Two swings side by side or overlaid, lined up at impact when both have a found swing. Each has
/// its club path, its label and its numbers in its own colour (this swing blue, the other gold).
struct CompareView: View {
    let primary: RecordedSwing

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dynamicTypeSize) private var textSize
    @State private var secondary: RecordedSwing
    @State private var model: CompareModel
    @State private var layout: CompareLayout = .sideBySide
    @State private var numbers: (Int, Int)?
    @State private var showPicker = false
    @State private var pendingSecondary: RecordedSwing?
    @State private var filmstrip = FilmstripThumbnails()

    init(primary: RecordedSwing, secondary: RecordedSwing) {
        self.primary = primary
        _secondary = State(initialValue: secondary)
        _model = State(initialValue: CompareModel(primary: primary, secondary: secondary))
    }

    var body: some View {
        VStack(spacing: 0) {
            topRow
            videos
                .frame(maxHeight: .infinity)
                .overlay(alignment: .bottomLeading) {
                    playbackGroup
                        .padding(Design.Space.gap)
                }
            panel
        }
        .background(Design.Palette.ground.ignoresSafeArea())
        .environment(\.colorScheme, .dark)
        // The model reads each swing's impact once, when it is made: made again when an analysis ends
        .onChange(of: [primary.isProcessing, secondary.isProcessing]) { before, now in
            if zip(before, now).contains(where: { $0 && !$1 }) { change(to: secondary) }
        }
        .task(id: ObjectIdentifier(model)) {
            numbers = (
                PracticeSessionController.numberToday(of: primary, modelContext: modelContext),
                PracticeSessionController.numberToday(of: secondary, modelContext: modelContext)
            )
            await model.prepare()
            // The strip shows this swing's frames; the shared timeline is in its seconds
            let range = model.range
            await filmstrip.load(
                url: primary.videoURL,
                range: max(0, range.lowerBound) ... max(max(0, range.lowerBound), min(range.upperBound, model.timeline.primaryDuration)),
                count: 6
            )
        }
        .onDisappear { model.stop() }
        .sheet(isPresented: $showPicker, onDismiss: {
            if let other = pendingSecondary {
                pendingSecondary = nil
                change(to: other)
            }
        }) {
            CompareSwingPicker(excluding: primary) { pendingSecondary = $0 }
        }
    }

    // MARK: - Top row

    /// Back, the two ways to show the pair, and a way to change the other swing. At the
    /// accessibility text sizes the three don't fit one line: the two ways take their own below.
    private var topRow: some View {
        VStack(spacing: Design.Space.tight) {
            HStack(spacing: Design.Space.tight) {
                PlainRoundButton(symbol: .back, label: "Back") {
                    model.stop()
                    dismiss()
                }
                .accessibilityIdentifier("compare.back")
                Spacer(minLength: 0)
                if !textSize.isAccessibilitySize {
                    layoutChoice
                    Spacer(minLength: 0)
                }
                Button("Change") {
                    model.pause()
                    showPicker = true
                }
                .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
                // Larger than this the video under it would have no room
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .accessibilityLabel("Change the other swing")
                .accessibilityIdentifier("compare.change")
            }
            if textSize.isAccessibilitySize { layoutChoice }
        }
        .padding(.horizontal, Design.Space.margin)
        .padding(.top, 4)
        .padding(.bottom, Design.Space.tight)
        .sensoryFeedback(.selection, trigger: layout)
    }

    private var layoutChoice: some View {
        DesignSegments(options: CompareLayout.allCases.map { (value: $0, title: $0.title) }, selection: $layout)
            .accessibilityIdentifier("compare.layout")
    }

    // MARK: - Videos

    @ViewBuilder
    private var videos: some View {
        switch layout {
        case .sideBySide:
            HStack(spacing: 2) {
                clip(.primary)
                clip(.secondary)
            }
        case .overlay:
            GeometryReader { geo in
                ZStack(alignment: .topLeading) {
                    LoopingPlayerLayer(player: model.primaryPlayer)
                    LoopingPlayerLayer(player: model.secondaryPlayer)
                        .opacity(0.5)
                    path(.primary, in: geo.size)
                    path(.secondary, in: geo.size)
                    VStack(alignment: .leading, spacing: 6) {
                        GlassChip(text: name(.primary), tint: CompareClip.primary.tint)
                        GlassChip(text: name(.secondary) + ", faded", tint: CompareClip.secondary.tint)
                    }
                    .padding(Design.Space.tight)
                }
                .allowsHitTesting(false)
            }
        }
    }

    private func clip(_ which: CompareClip) -> some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                LoopingPlayerLayer(player: which == .primary ? model.primaryPlayer : model.secondaryPlayer)
                path(which, in: geo.size)
                GlassChip(text: name(which), tint: which.tint)
                    .padding(Design.Space.tight)
            }
            .allowsHitTesting(false)
        }
        .background(Design.Palette.surface)
        .clipped()
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(label(which))
    }

    private func path(_ which: CompareClip, in container: CGSize) -> some View {
        let size = which == .primary ? model.primarySize : model.secondarySize
        let swing = which == .primary ? primary : secondary
        let time = model.shownTime(which)
        return ClubTrailOverlayView(
            fullSmoothedTrail: which == .primary ? model.primaryPath : model.secondaryPath,
            currentFrame: Int(time * swing.frameRate),
            currentTime: time,
            isPlaying: model.isPlaying,
            videoSize: size,
            videoRect: OverlayLayoutHelper.calculateVideoRect(containerSize: container, videoSize: size),
            isVisible: true,
            fadeAfter: which == .primary ? model.primaryImpact : model.secondaryImpact
        )
        .allowsHitTesting(false)
    }

    /// "Swing 4"
    private func name(_ which: CompareClip) -> String {
        guard let numbers else { return which == .primary ? "This Swing" : "The Other" }
        return "Swing \(which == .primary ? numbers.0 : numbers.1)"
    }

    /// "Swing 4 · Today", "Swing 2 · 15 Nov"
    private func label(_ which: CompareClip) -> String {
        let swing = which == .primary ? primary : secondary
        return CompareText.label(name: name(which), recordedAt: swing.recordedAt)
    }

    /// One frame back, one forward, and the speed, on the picture as on the review screen
    private var playbackGroup: some View {
        GlassControlGroup {
            Button { model.step(by: -1) } label: {
                Image(symbol: .stepBack)
                    .frame(width: Design.Space.target, height: Design.Space.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back one frame")
            Button { model.step(by: 1) } label: {
                Image(symbol: .stepForward)
                    .frame(width: Design.Space.target, height: Design.Space.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Forward one frame")
            Button(action: model.cycleSpeed) {
                Text(StudioTransport.speedLabel(model.rate))
                    .font(Design.TextStyle.detailStrong)
                    .monospacedDigit()
                    .frame(minWidth: Design.Space.target, minHeight: Design.Space.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Playback speed \(StudioTransport.speedLabel(model.rate))")
            .accessibilityHint("Changes to the next speed")
            .accessibilityIdentifier("compare.speed")
        }
    }

    // MARK: - Panel

    /// The timeline that drives both, how the two are lined up, and each swing's numbers
    private var panel: some View {
        DesignPanel(spacing: 10) {
            HStack(alignment: .top, spacing: Design.Space.gap) {
                DesignPlayButton(isPlaying: model.isPlaying, action: model.togglePlay)
                    .opacity(model.isReady ? 1 : 0.4)
                    .disabled(!model.isReady)
                    .accessibilityLabel(model.isPlaying ? "Pause both" : "Play both")
                    .accessibilityIdentifier("compare.play")
                CompareTimelineStrip(model: model, thumbnails: filmstrip.images)
            }
            Text(model.timeline.isSyncedAtImpact ? "Lined up at impact" : "Lined up at the start: \(unsyncedReason)")
                .font(Design.TextStyle.note)
                .foregroundStyle(Design.Palette.secondText)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("compare.lineUp")
            HStack(alignment: .top, spacing: 10) {
                stats(.primary)
                stats(.secondary)
            }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
    }

    /// Which swing has no found swing, and why, in golfer words
    private var unsyncedReason: String {
        CompareText.unsynced(this: found(.primary), other: found(.secondary))
    }

    private func found(_ which: CompareClip) -> CompareText.Found {
        let swing = which == .primary ? primary : secondary
        if (which == .primary ? model.primaryImpact : model.secondaryImpact) != nil { return .found }
        if swing.isProcessing { return .analysing }
        return swing.analysisFailure != nil || (swing.analysisCache == nil && swing.clubs == nil) ? .notAnalysed : .notFound
    }

    /// One swing's numbers, under its colour: the tempo, and how long back and down took
    private func stats(_ which: CompareClip) -> some View {
        let swing = which == .primary ? primary : secondary
        let numbers = CompareText.numbers(swing.decodedMetrics)
        let found = found(which)
        return VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Circle()
                    .fill(which.tint)
                    .frame(width: 10, height: 10)
                    .accessibilityHidden(true)
                Text(label(which))
                    .font(Design.TextStyle.note)
                    .foregroundStyle(Design.Palette.secondText)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Text(numbers.tempo ?? "–")
                .font(Design.TextStyle.title)
                .monospacedDigit()
                .foregroundStyle(Design.Palette.text)
            Text(numbers.timing ?? CompareText.without(found))
                .font(Design.TextStyle.note)
                .monospacedDigit()
                .foregroundStyle(Design.Palette.secondText)
                .lineLimit(textSize.isAccessibilitySize ? 2 : 1)
                .minimumScaleFactor(0.8)
                .fixedSize(horizontal: false, vertical: true)
        }
        .designCard(raised: true, padding: Design.Space.gap)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(CompareText.spoken(label: label(which), metrics: swing.decodedMetrics, found: found))
    }

    // MARK: - Actions

    private func change(to other: RecordedSwing) {
        model.stop()
        numbers = nil
        model = CompareModel(primary: primary, secondary: other)
        secondary = other
    }
}

// MARK: - CompareText

/// What Compare says about a swing, worked out apart from the views
enum CompareText {
    /// "Swing 4 · Today", "Swing 2 · Sat 15 Nov"
    static func label(name: String, recordedAt: Date) -> String {
        name + " · " + SwingText.dayTitle(recordedAt)
    }

    /// "3.6:1" and "Back 1.01 s · down 0.28 s"; nil where the swing has no timing
    static func numbers(_ metrics: SwingMetrics?) -> (tempo: String?, timing: String?) {
        guard let metrics, metrics.tempoRatio > 0, metrics.tempoRatio.isFinite else { return (nil, nil) }
        let tempo = SwingText.tempo(Double(metrics.tempoRatio))
        guard metrics.backswingDuration > 0, metrics.downswingDuration > 0 else { return (tempo, nil) }
        return (tempo, String(format: "Back %.2f s · down %.2f s", metrics.backswingDuration, metrics.downswingDuration))
    }

    /// In place of the timing. A swing can be found without its tempo: its start was not seen.
    static func without(_ found: Found) -> String {
        switch found {
        case .found: "Tempo not measured"
        case .notFound: "No swing found"
        case .analysing: "Still being analysed"
        case .notAnalysed: "Not analysed"
        }
    }

    /// Whether a swing was found in a clip, or that it isn't known
    enum Found {
        case found, notFound, analysing, notAnalysed
    }

    /// Why the two are not lined up at impact. What isn't known yet comes before what is.
    static func unsynced(this: Found, other: Found) -> String {
        switch (this, other) {
        case (.analysing, .analysing): "both are still being analysed"
        case (.analysing, _): "this one is still being analysed"
        case (_, .analysing): "the other is still being analysed"
        case (.notAnalysed, .notAnalysed): "neither has been analysed"
        case (.notAnalysed, _): "this one hasn't been analysed"
        case (_, .notAnalysed): "the other hasn't been analysed"
        case (.notFound, .notFound): "no swing found in either"
        case (.notFound, _): "no swing found in this one"
        default: "no swing found in the other"
        }
    }

    static func spoken(label: String, metrics: SwingMetrics?, found: Found) -> String {
        guard let metrics, metrics.tempoRatio > 0, metrics.tempoRatio.isFinite else {
            return label + ", " + without(found).lowercased()
        }
        var text = label + ", " + SwingText.tempoSpoken(Double(metrics.tempoRatio))
        if metrics.backswingDuration > 0, metrics.downswingDuration > 0 {
            text += String(format: ", back %.2f seconds, down %.2f seconds", metrics.backswingDuration, metrics.downswingDuration)
        }
        return text
    }
}

// MARK: - CompareTimelineStrip

/// The shared timeline: this swing's frames, the impact mark when the two are lined up, and the
/// playhead. Drag to move both; tap Impact to go to it.
private struct CompareTimelineStrip: View {
    let model: CompareModel
    let thumbnails: [UIImage]

    static let stripHeight: CGFloat = 44

    var body: some View {
        VStack(spacing: 2) {
            GeometryReader { geo in
                let width = geo.size.width
                ZStack(alignment: .leading) {
                    frames
                        .clipShape(RoundedRectangle(cornerRadius: Design.Radius.strip, style: .continuous))
                    if let fraction = impactFraction {
                        Rectangle()
                            .fill(Design.Palette.impact)
                            .frame(width: 2, height: geo.size.height)
                            .offset(x: width * fraction - 1)
                    }
                    RoundedRectangle(cornerRadius: Design.Radius.mark)
                        .fill(Design.Palette.playhead)
                        .frame(width: 4, height: geo.size.height + 8)
                        .overlay(RoundedRectangle(cornerRadius: Design.Radius.mark).strokeBorder(Design.Palette.markEdge, lineWidth: 1))
                        .offset(x: width * fraction(of: model.position) - 2)
                }
                .frame(height: geo.size.height)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let share = min(max(value.location.x / max(width, 1), 0), 1)
                            model.scrub(to: model.range.lowerBound + share * length)
                        }
                )
            }
            .frame(height: Self.stripHeight)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("Position in both swings")
            .accessibilityValue(String(format: "%.2f seconds", model.position))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: model.step(by: 1)
                case .decrement: model.step(by: -1)
                @unknown default: break
                }
            }
            .accessibilityIdentifier("compare.timeline")

            // Only when the two are lined up at impact: without it the row would be an empty gap
            if let fraction = impactFraction {
                GeometryReader { geo in
                    Button("Impact") { model.jumpToImpact() }
                        .font(Design.TextStyle.label.weight(.semibold))
                        .foregroundStyle(Design.Palette.impact)
                        .buttonStyle(.plain)
                        .frame(minWidth: 52, minHeight: 26)
                        .contentShape(Rectangle())
                        .position(x: min(max(geo.size.width * fraction, 26), geo.size.width - 26), y: 13)
                        .accessibilityLabel("Go to impact")
                        .accessibilityIdentifier("compare.impact")
                }
                .frame(height: 26)
                .dynamicTypeSize(...DynamicTypeSize.xxLarge)
            }
        }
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
                        // minHeight 0 as well, or a portrait frame reports its own height
                        .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                        .clipped()
                }
            }
            .background(Design.Palette.raised)
        }
    }

    private var length: Double { max(model.range.upperBound - model.range.lowerBound, 0.001) }

    private func fraction(of time: Double) -> CGFloat {
        CGFloat(min(max((time - model.range.lowerBound) / length, 0), 1))
    }

    private var impactFraction: CGFloat? {
        guard model.timeline.isSyncedAtImpact, let impact = model.primaryImpact else { return nil }
        return fraction(of: impact)
    }
}

// MARK: - CompareLayout

enum CompareLayout: String, CaseIterable, Identifiable {
    case sideBySide, overlay
    var id: String { rawValue }
    var title: String {
        switch self {
        case .sideBySide: "Side by Side"
        case .overlay: "Overlaid"
        }
    }
}

// MARK: - CompareSwingPicker

/// Choose the other swing: every other swing as a tile, by day, newest first
struct CompareSwingPicker: View {
    let excluding: RecordedSwing
    let onPick: (RecordedSwing) -> Void
    /// "Film a Swing", offered when there is no other swing. Nil where filming can't start from here.
    var onFilm: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Query(sort: \RecordedSwing.recordedAt, order: .reverse) private var swings: [RecordedSwing]
    @State private var previews = SwingPreviewStore()

    var body: some View {
        let candidates = swings.filter { $0.id != excluding.id }
        ScrollView {
            if candidates.isEmpty {
                none
            } else {
                LazyVStack(alignment: .leading, spacing: 18) {
                    ForEach(SwingDay.days(visible: candidates, all: swings)) { day in
                        VStack(alignment: .leading, spacing: Design.Space.tight) {
                            Text(day.title)
                                .font(Design.TextStyle.headline)
                                .foregroundStyle(Design.Palette.text)
                                .accessibilityAddTraits(.isHeader)
                            LazyVGrid(columns: SwingTile.gridColumns, spacing: SwingTile.gridSpacing) {
                                ForEach(day.tiles) { tile in
                                    Button {
                                        dismiss()
                                        onPick(tile.swing)
                                    } label: {
                                        SwingTile(swing: tile.swing, number: tile.number, previews: previews, hint: "Compares it with this swing")
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                }
                .padding(.horizontal, Design.Space.margin)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
        }
        .designSheet(title: "Compare With") { dismiss() }
    }

    /// This is the only swing: say so, and offer the way to another
    private var none: some View {
        DesignEmptyState(
            symbol: .compare,
            title: "No Other Swings Yet",
            message: "Film another swing to compare it with this one."
        ) {
            if let onFilm {
                Button {
                    dismiss()
                    onFilm()
                } label: {
                    Label("Film a Swing", symbol: .film)
                }
                .buttonStyle(DesignCapsuleButtonStyle())
                .accessibilityIdentifier("compare.film")
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 120)
        .padding(.horizontal, Design.Space.margin)
        .accessibilityIdentifier("compare.none")
    }
}
