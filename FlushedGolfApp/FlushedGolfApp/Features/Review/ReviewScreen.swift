// MARK: - ReviewScreen.swift

// FlushedGolf - The redesigned review screen: the swing at the screen's full width, tools floating
// on it, and the findings in a sheet that stays open underneath
//
// R2 and R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn on the mock-up canvas (row "Redesign
// R1", boards A1 to A3, and the R3 review row). The owner accepted it on the phone on 19 Nov 2026
// and it is the app's only review screen since R5.
//
// What it reuses unchanged: the player and analysis (VideoPlayerViewModel), every overlay, the
// drawing itself (DrawingState, DrawingCanvasView), and today's compare picker and Share sheet.

import AVFoundation
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - ReviewPresenter

/// What the screen has asked to open. The findings sheet is always presented, so everything else
/// is presented from inside it; the buttons on the video only say what they want.
@MainActor
@Observable
final class ReviewPresenter {
    var layers = false
    var share = false
    var comparePicker = false
    var compareWith: RecordedSwing?
    @ObservationIgnored var pendingCompare: RecordedSwing?
    /// "Film a Swing" from the compare picker, when this is the only swing: the review closes and
    /// the camera opens
    var wantsFilm = false
    var strike = false
    var tempoTrainer = false
    /// How to Film, from a video where no swing was found
    var howToFilm = false
    /// Strobe Effect: the club heads made once for this swing, shared by the video and Share
    let strobe = ReviewStrobe()
}

extension VideoPlayerViewModel {
    /// The swing's analysis as the review holds it, with the found swing: what Share and the
    /// Strobe Effect are made from
    var analysisForExport: SwingAnalysisResult {
        var result = SwingAnalysisResult(
            version: cacheVersion,
            frames: frameCache,
            metrics: swingMetrics,
            ballFlight: ballFlight,
            shotOutcome: shotOutcome,
            cameraView: detectedCameraView,
            validationResult: validationResult,
            pipelineMetrics: pipelineMetrics
        )
        // The found swing goes with it, or the export draws every club position in the clip
        result.clubSwing = clubSwing
        return result
    }
}

// MARK: - ReviewScreen

struct ReviewScreen: View {
    let swing: RecordedSwing
    var animationNamespace: Namespace.ID?
    /// The Swings list as it was shown, top to bottom: a sideways swipe on the video moves along it
    var order: [UUID] = []
    /// Opens the swing beside this one (`SwingReviewDestination` swaps it in place); nil: no swiping
    var onOpenNeighbour: ((UUID, ReviewSwipe) -> Void)?

    @State private var viewModel: VideoPlayerViewModel
    @State private var presenter = ReviewPresenter()
    @State private var drawingState = DrawingState()
    @State private var filmstrip = FilmstripThumbnails()
    @State private var stills = ReviewStills()

    @State private var sheetShown = false
    /// The video can't be shown: the sheet stays down and the screen says why, then closes
    @State private var failed = false
    /// Back was tapped: the sheet is on its way out and must not be put back
    @State private var closing = false
    @State private var detent: PresentationDetent = .height(ReviewLayout.restSheetHeight)
    /// The sheet's top edge on the screen, as it reports it; nil until it has
    @State private var sheetTop: CGFloat?
    /// Half the screen, less what the sheet's height leaves out below: the middle stop's height
    @State private var middleStop: CGFloat = 0
    /// Where that edge is at rest, from the screen's size
    @State private var restTopSeen: CGFloat = 0

    /// Drawing: the sheet holds the tools, and the video's taps belong to the canvas
    @State private var isDrawing = false
    /// The tools step aside a moment after playback starts, and come back when it stops
    @State private var toolsHidden = false
    @State private var hideTask: Task<Void, Never>?
    /// The share of the swing with a measured club head, for the note when it is low
    @State private var tracked: Double?
    @State private var noteDismissed = false

    @State private var swingNumber: Int?
    @State private var showingError = false
    @State private var reloadTask: Task<Void, Never>?
    /// "Analyse Again" was chosen here and has not ended
    @State private var analysingAgain = false
    /// It ended without a new analysis: the earlier one is still shown
    @State private var analyseAgainFailed = false

    /// The path is drawn by part of the swing here (blue back, orange down); Layers can switch it
    /// to speed. Its own setting, so today's review screen keeps its own.
    @AppStorage("showPhaseMarkers") private var showPhaseMarkers = true
    /// One setting for every swing: it holds as the golfer swipes on (users' request, 5 Dec 2026)
    @AppStorage(UserPreferences.Keys.reviewSound) private var soundOn = true
    @ScaledMetric(relativeTo: .subheadline) private var textScale: CGFloat = 1

    @Environment(\.dismiss) private var dismiss
    /// With Reduce Motion on, the tools and the sheet change places without sliding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// For "Film a Swing" from the compare picker; nil where the screen is shown without the app's
    /// navigation
    @Environment(AppNavigation.self) private var navigation: AppNavigation?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.services) private var services
    @Environment(NavigationRouter.self) private var router: NavigationRouter?

    /// Pinch to zoom on the video, and where the current pinch or pan began
    @State private var zoom = ReviewZoom()
    @State private var pinchStart: ReviewZoom?
    @State private var dragStart: ReviewZoom?
    /// A pinch happened during the current drag: its end is not a swipe
    @State private var dragSawPinch = false
    /// How far the video follows a sideways drag at 1× before the swipe decides
    @State private var swipeNudge: CGFloat = 0
    /// The faint arrows that say a swipe opens the next swing: shown when the swing opens (and so
    /// after each swipe, which opens a new screen), gone after `SwipeHint.shownFor`
    @State private var swipeHintShown = true

    init(
        swing: RecordedSwing, namespace: Namespace.ID? = nil,
        order: [UUID] = [], onOpenNeighbour: ((UUID, ReviewSwipe) -> Void)? = nil
    ) {
        self.swing = swing
        self.animationNamespace = namespace
        self.order = order
        self.onOpenNeighbour = onOpenNeighbour
        _viewModel = State(initialValue: ViewModelStore.shared.getOrCreateViewModel(for: swing))
    }

    /// 0 with the sheet at rest, 1 once it has risen 60 pt. Only a rise counts: another sheet
    /// opening over this one moves it down, which is not the golfer pulling it up.
    private var raise: Double {
        guard let sheetTop, restTopSeen > 0 else { return 0 }
        return Double(min(1, max(0, (restTopSeen - sheetTop) / 60)))
    }

    /// The sheet's lowest height: at rest it grows with the text size, so its two lines are never
    /// cut, and with a note when there is one; while drawing it is the height of the tools
    private var restHeight: CGFloat {
        if isDrawing { return ReviewLayout.drawSheetHeight + 30 * (min(textScale, 1.4) - 1) }
        let scale = min(textScale, 1.75)
        return ReviewLayout.restSheetHeight + 130 * (scale - 1) + (sheetNote == nil ? 0 : ReviewLayout.noteHeight * scale)
            + (offersHowToFilm ? ReviewLayout.howToFilmHeight : 0)
    }

    /// With no swing found, the sheet at rest has a way on: How to Film
    private var offersHowToFilm: Bool {
        // Not `observations`, which measures the whole swing: this is read on every frame of a drag
        viewModel.clubSwing == nil && viewModel.hasReadAStoredAnalysis && ReviewRest.state(
            foundSwing: false, isProcessing: swing.isProcessing,
            hasReadAnalysis: viewModel.hasReadAnalysis, failed: swing.analysisFailure != nil
        ) == .noSwing
    }

    /// The video and the tools over it answer while the sheet is no higher than this. At the largest
    /// text the resting sheet is taller than the middle stop, and Back must still work.
    private var usableThrough: PresentationDetent {
        middleStop > 0 && restHeight >= middleStop - 8 ? .height(restHeight) : .medium
    }

    /// Below half the swing with a measured club head, the path is mostly filled in: say so, with
    /// what to change (the owner's decision, 18 Nov 2026, in place of a "Tracked" number)
    static let lowTracking = 0.5

    private var trackingNote: String? {
        // A club that left the picture is said in the findings, with what to change
        guard viewModel.clubSwing != nil, viewModel.clubLeaving == nil, let tracked, tracked < Self.lowTracking else { return nil }
        let percent = Int((tracked * 100).rounded())
        return "The club was followed for only \(percent)% of the swing, so parts of the path are filled in. Keep the whole club in the picture, in good light."
    }

    /// With no swing found, why not is the screen's main line, so it stays; any other note can be
    /// put away
    private var noteStays: Bool {
        viewModel.clubSwing == nil
    }

    /// Putting the note away: not while the swing is being analysed again; a failed "Analyse
    /// Again" is put away for good; the others as before
    private var noteDismissal: (() -> Void)? {
        if analysingAgain { return nil }
        if analyseAgainFailed { return { analyseAgainFailed = false } }
        return noteStays ? nil : { noteDismissed = true }
    }

    /// The note at rest: what the analysis has to say (no swing found and why; not analysed yet),
    /// or that the club was lost for much of the swing
    private var sheetNote: String? {
        if analysingAgain { return ReviewText.analysingAgain }
        guard !swing.isProcessing else { return nil }
        if analyseAgainFailed { return ReviewText.analyseAgainFailed }
        if noteStays {
            // Failed with nothing stored: the notice would say it is analysed at the next launch,
            // and it isn't. The sheet says it failed, and what to do.
            if swing.analysisFailure != nil, !viewModel.hasReadAStoredAnalysis { return nil }
            return viewModel.analysisNotice
        }
        return noteDismissed ? nil : viewModel.analysisNotice ?? trackingNote
    }

    var body: some View {
        // The reader keeps to the safe area so it can report the insets; what it holds fills the screen
        GeometryReader { geo in
            let insets = geo.safeAreaInsets
            let container = CGSize(
                width: geo.size.width + insets.leading + insets.trailing,
                height: geo.size.height + insets.top + insets.bottom
            )
            // A sheet's height is counted above the bottom safe area
            let restTop = container.height - restHeight - insets.bottom
            let top = min(ReviewLayout.sheetTop(reported: sheetTop) ?? restTop, restTop)
            let frame = ReviewLayout.videoFrame(
                container: container, sheetTop: top, restTop: restTop, aspect: viewModel.displayAspectRatio
            )
            ZStack(alignment: .topLeading) {
                Design.Palette.ground
                ReviewVideo(
                    viewModel: viewModel, drawingState: drawingState, size: frame.size, isDrawing: isDrawing,
                    strobe: presenter.strobe,
                    zoom: zoom, onResetZoom: resetZoom,
                    labelArea: Self.labelArea(insets: insets, frame: frame, container: container),
                    swingName: menuTitle
                )
                // Drawing keeps every touch for the canvas: no pinch, pan or swipe then
                .gesture(magnify(in: frame.size), isEnabled: !isDrawing)
                .simultaneousGesture(drag(in: frame.size, originX: frame.minX), isEnabled: !isDrawing)
                .accessibilityZoomAction { action in
                    let factor: CGFloat = action.direction == .zoomIn ? 1.5 : 1 / 1.5
                    let centre = CGPoint(x: frame.width / 2, y: frame.height / 2)
                    zoom = ReviewZoom.pinched(from: zoom, by: factor, anchor: centre, in: frame.size)
                }
                .accessibilityActions {
                    if canSwipe(.previous) { Button("Newer swing") { open(.previous) } }
                    if canSwipe(.next) { Button("Older swing") { open(.next) } }
                }
                .offset(x: frame.minX + swipeNudge, y: frame.minY)
                // The owner, 29 Nov 2026: swiping to the next swing "is not clear to the user"
                SwipeHint(
                    newer: canSwipe(.previous), older: canSwipe(.next),
                    isShown: swipeHintShown && !zoom.isZoomed && !isDrawing && top >= restTop - 20
                )
                .frame(width: frame.width, height: frame.height)
                .offset(x: frame.minX + swipeNudge, y: frame.minY)
                controls(restTop: restTop, insets: insets, raised: top < restTop - 20)
            }
            .frame(width: container.width, height: container.height, alignment: .topLeading)
            .ignoresSafeArea()
            .onChange(of: restTop, initial: true) { _, new in restTopSeen = new }
            .onChange(of: container.height / 2 - insets.bottom, initial: true) { _, new in middleStop = new }
            .task {
                try? await Task.sleep(for: .seconds(SwipeHint.shownFor))
                withAnimation(reduceMotion ? nil : .easeOut(duration: 0.6)) { swipeHintShown = false }
            }
        }
        .environment(\.colorScheme, .dark)
        .modifier(ZoomBack(sourceID: swing.id, namespace: animationNamespace))
        .navigationBarHidden(true)
        .toolbar(.hidden, for: .tabBar)
        .sheet(isPresented: $sheetShown, onDismiss: {
            // Back takes the sheet down first; the screen follows once it has gone. A video that
            // can't be shown takes it down too, and then says so.
            if closing {
                dismiss()
                if presenter.wantsFilm {
                    // The camera is a cover over everything: it opens once this screen has gone
                    let navigation = navigation
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(600))
                        navigation?.startFilming()
                    }
                }
            } else if failed {
                showingError = true
            }
        }) {
            ReviewSheet(
                viewModel: viewModel,
                swing: swing,
                observations: observations,
                presenter: presenter,
                detent: $detent,
                restDetent: .height(restHeight),
                raise: raise,
                isDrawing: isDrawing,
                note: sheetNote,
                offersHowToFilm: offersHowToFilm,
                onDismissNote: noteDismissal,
                thumbnails: filmstrip.images,
                stills: stills,
                showPhaseMarkers: $showPhaseMarkers,
                drawingState: drawingState,
                onChooseView: analysingAgain || swing.isProcessing ? nil : { chooseView($0) },
                onTop: { sheetTop = $0 }
            )
            .presentationDetents(isDrawing ? [.height(restHeight)] : [.height(restHeight), .medium, .large], selection: $detent)
            .presentationBackgroundInteraction(isDrawing ? .enabled : .enabled(upThrough: usableThrough))
            .presentationContentInteraction(.scrolls)
            .presentationDragIndicator(.visible)
            .presentationCornerRadius(Design.Radius.sheet)
            .presentationBackground(Design.Palette.surface)
            .interactiveDismissDisabled()
        }
        .alert("Could not load this swing", isPresented: $showingError) {
            Button("OK") { close() }
        } message: {
            Text(viewModel.videoFailure ?? "")
        }
        .onAppear {
            router?.hideTabBar = true
            // The cached view model may have been cleaned up the last time this screen closed
            viewModel.restorePlaybackIfNeeded()
            viewModel.isMuted = !soundOn
            viewModel.play()
            // Half speed to start with, as today's review screen does
            viewModel.setPlaybackRate(0.5)
            detent = .height(restHeight)
            #if DEBUG
            // Development only: `--open-findings` opens with the findings pulled up, for a
            // screenshot where taps can't be sent (the Duo, 7 Dec 2026)
            if ProcessInfo.processInfo.arguments.contains("--open-findings") { detent = .large }
            #endif
        }
        .onDisappear {
            router?.hideTabBar = false
            // What was seen counts toward asking for a rating, from the Swings list (`ReviewRequest`)
            let reviewRequest = ReviewRequest()
            if viewModel.clubSwing != nil { reviewRequest.noteReviewed(swingWithPath: swing.id) }
            if presenter.strobe.isOn, presenter.strobe.state == .ready { reviewRequest.noteStrobeSeen() }
            viewModel.cleanup()
        }
        .task(id: swing.id) {
            swingNumber = PracticeSessionController.numberToday(of: swing, modelContext: modelContext)
            // Drawings are saved with the swing after every change
            drawingState.load(SwingAnnotations.decode(swing.annotationsData))
            drawingState.onChange = { [swing, modelContext] annotations in
                swing.annotationsData = SwingAnnotations.encode(annotations)
                try? modelContext.save()
            }
            // The sheet goes up once the screen has arrived: presenting during the push is dropped
            try? await Task.sleep(for: .milliseconds(450))
            if !Task.isCancelled, !failed { sheetShown = true }
            await putTheSheetBackIfItWasRefused()
        }
        .task(id: viewModel.visibleRange) {
            guard let range = viewModel.visibleRange else { return }
            await filmstrip.load(url: swing.videoURL, range: range, count: 6)
        }
        .task(id: viewModel.clubSwing) {
            guard let found = viewModel.clubSwing else { return }
            await stills.load(url: swing.videoURL, top: found.top.time, impact: found.impact.time)
        }
        .task(id: viewModel.sortedFrames.count) {
            guard let found = viewModel.clubSwing else { return }
            tracked = StudioMetricsStrip.trackedFraction(
                frames: viewModel.sortedFrames,
                start: found.takeaway.time,
                end: found.impact.time + StudioMetricsStrip.trackedTail
            )
        }
        // The sheet's lowest height changes with a note and with drawing: keep it there
        .onChange(of: restHeight) { old, new in
            if isDrawing || detent == .height(old) { detent = .height(new) }
        }
        .onChange(of: viewModel.isPlaying, initial: true) { _, playing in
            hideTask?.cancel()
            if playing {
                hideTask = Task {
                    try? await Task.sleep(for: .seconds(2.5))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.3)) { toolsHidden = true }
                }
            } else {
                withAnimation(.easeOut(duration: 0.15)) { toolsHidden = false }
            }
        }
        .onChange(of: swing.isProcessing) { was, now in
            if was, !now { scheduleReload() }
        }
        .onChange(of: swing.poses) { old, new in
            if old == nil, new != nil, viewModel.poseKeypoints.isEmpty { scheduleReload() }
        }
        .onChange(of: swing.metrics) { old, new in
            if old == nil, new != nil, viewModel.swingMetrics == nil { scheduleReload() }
        }
        // Only a video that can't be shown closes the screen. The alert and the sheet can't both be
        // presented from here, so the sheet comes down first.
        .onChange(of: viewModel.videoFailure, initial: true) { _, failure in
            guard failure != nil, !failed else { return }
            failed = true
            if sheetShown { sheetShown = false } else { showingError = true }
        }
        // "Film a Swing" on the compare picker: once the picker has gone, this screen closes
        .onChange(of: presenter.comparePicker) { _, shown in
            if !shown, presenter.wantsFilm { close() }
        }
        .onChange(of: sheetShown) { _, shown in
            guard !shown, !closing, !failed else { return }
            // The system took the sheet away without being asked (a swipe back that was let
            // go). The video goes back to full size, and the sheet comes back.
            sheetTop = nil
            Task {
                try? await Task.sleep(for: .milliseconds(500))
                if !closing { sheetShown = true }
            }
        }
    }

    // MARK: - On the video

    /// Back, share and more at the top; frame step, speed and the tools at the bottom, above the
    /// resting sheet. The bottom groups step aside while the sheet is up, and a moment after
    /// playback starts. While drawing: undo, redo, delete and Done at the top, frame step below.
    ///
    /// The side insets count too: on an iPhone Duo's outer screen the status bar and the camera are
    /// a column at the right, and until 28 Nov 2026 Share, More and Done sat under them.
    private func controls(restTop: CGFloat, insets: EdgeInsets, raised: Bool) -> some View {
        VStack(alignment: .leading, spacing: Design.Space.tight) {
            if isDrawing {
                HStack(alignment: .top, spacing: Design.Space.tight) {
                    GlassControlGroup {
                        drawButton(.undo, "Undo", enabled: drawingState.canUndo) { drawingState.undo() }
                        drawButton(.redo, "Redo", enabled: drawingState.canRedo) { drawingState.redo() }
                        drawButton(.delete, "Delete selected drawing", enabled: drawingState.selectedID != nil) { drawingState.deleteSelected() }
                    }
                    Spacer()
                    GlassTextButton(title: "Done") { stopDrawing() }
                        .accessibilityIdentifier("draw.done")
                }
                GlassChip(text: drawingState.hint)
            } else {
                HStack(alignment: .top, spacing: Design.Space.tight) {
                    GlassRoundButton(symbol: .back, label: "Back to swings") { close() }
                        .accessibilityIdentifier("review.back")
                    Spacer()
                    if zoom.isZoomed {
                        // As the Camera app shows it; a tap goes back to 1×
                        GlassTextButton(title: zoom.label) { resetZoom() }
                            .accessibilityLabel("Zoomed \(zoom.label)")
                            .accessibilityHint("Back to the whole picture")
                            .accessibilityIdentifier("review.zoom")
                        Spacer()
                    }
                    GlassRoundButton(symbol: .share, label: "Share") {
                        viewModel.pause()
                        presenter.share = true
                    }
                    .accessibilityIdentifier("review.share")
                    moreMenu
                }
                // Which swing this is, as golfers swipe from one to the next (users' request,
                // 5 Dec 2026): the number the Swings list shows, in the middle of the bar; the
                // zoom takes its place
                .overlay {
                    if !zoom.isZoomed, let swingNumber {
                        GlassChip(text: "Swing \(swingNumber)")
                            .allowsHitTesting(false)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("review.swingNumber")
                    }
                }
            }
            Spacer(minLength: 0)
            HStack(alignment: .bottom) {
                playbackGroup
                Spacer()
                if !isDrawing {
                    GlassToolColumn(tools: tools)
                }
            }
            .opacity(raised || (toolsHidden && !isDrawing) ? 0 : 1)
            .allowsHitTesting(!(raised || (toolsHidden && !isDrawing)))
            .animation(.easeOut(duration: 0.15), value: raised)
        }
        .padding(.leading, Design.Space.margin + insets.leading)
        .padding(.trailing, Design.Space.margin + insets.trailing)
        .padding(.top, insets.top + 2)
        .padding(.bottom, 14)
        .frame(height: max(0, restTop), alignment: .top)
    }

    // MARK: - Zoom and swipe

    /// Where the plane lines' names may go, in the video's space: below the top buttons and clear
    /// of the side insets
    private static func labelArea(insets: EdgeInsets, frame: CGRect, container: CGSize) -> CGRect {
        CGRect(
            x: insets.leading - frame.minX, y: insets.top + 56 - frame.minY,
            width: container.width - insets.leading - insets.trailing,
            height: container.height
        )
    }

    /// Two fingers zoom about the point between them, from 1× to 4×
    private func magnify(in size: CGSize) -> some Gesture {
        MagnifyGesture(minimumScaleDelta: 0.01)
            .onChanged { value in
                let start = pinchStart ?? zoom
                pinchStart = start
                zoom = ReviewZoom.pinched(from: start, by: value.magnification, anchor: value.startLocation, in: size)
            }
            .onEnded { _ in
                pinchStart = nil
                // A pinch that ends just above 1× settles at 1×
                if !zoom.isZoomed { withAnimation(.snappy(duration: 0.2)) { zoom = ReviewZoom() } }
            }
    }

    /// One finger: zoomed, it pans; at 1× a sideways swipe opens the swing beside this one. A drag
    /// that began zoomed is always a pan, so the two never fight.
    private func drag(in size: CGSize, originX: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12)
            .onChanged { value in
                let start = dragStart ?? zoom
                dragStart = start
                if pinchStart != nil { dragSawPinch = true }
                guard !dragSawPinch else { return }
                if start.isZoomed {
                    zoom = ReviewZoom.panned(from: start, by: value.translation, in: size)
                } else if onOpenNeighbour != nil, abs(value.translation.width) > abs(value.translation.height) {
                    // The video follows the finger a little, so the swipe is felt before it acts
                    swipeNudge = value.translation.width * 0.25
                }
            }
            .onEnded { value in
                let start = dragStart
                let pinched = dragSawPinch
                dragStart = nil
                dragSawPinch = false
                withAnimation(.snappy(duration: 0.2)) { swipeNudge = 0 }
                guard let start, !start.isZoomed, !pinched,
                      let swipe = ReviewSwipe.of(translation: value.translation, startX: value.startLocation.x + originX)
                else { return }
                open(swipe)
            }
    }

    private func resetZoom() {
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { zoom = ReviewZoom() }
    }

    private func canSwipe(_ swipe: ReviewSwipe) -> Bool {
        onOpenNeighbour != nil && swipe.target(from: swing.id, in: order) != nil
    }

    /// The swing beside this one; at either end of the list, a bump and nothing else
    private func open(_ swipe: ReviewSwipe) {
        guard let onOpenNeighbour, let target = swipe.target(from: swing.id, in: order) else {
            UIImpactFeedbackGenerator(style: .rigid).impactOccurred()
            return
        }
        UISelectionFeedbackGenerator().selectionChanged()
        viewModel.pause()
        onOpenNeighbour(target, swipe)
    }

    private func drawButton(_ symbol: Design.Symbol, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(symbol: symbol)
                .frame(width: Design.Space.target, height: Design.Space.target)
                .contentShape(Rectangle())
        }
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }

    private func startDrawing() {
        viewModel.pause()
        drawingState.isDrawingEnabled = true
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { isDrawing = true }
    }

    private func stopDrawing() {
        drawingState.isDrawingEnabled = false
        drawingState.selectedID = nil
        withAnimation(reduceMotion ? nil : .snappy(duration: 0.25)) { isDrawing = false }
    }

    private var tools: [GlassTool] {
        var list = [
            GlassTool(id: "layers", title: "Layers", symbol: .layers) { presenter.layers = true },
            GlassTool(id: "draw", title: "Draw", symbol: .draw) { startDrawing() },
        ]
        if viewModel.clubSwing != nil {
            list.append(GlassTool(id: "strike", title: "Strike", symbol: .strike) {
                viewModel.pause()
                presenter.strike = true
            })
        }
        // Only for swings filmed at 240 fps (the owner, 2 Dec 2026)
        if ReviewStrobe.isAvailable(frameRate: swing.frameRate, hasSwing: viewModel.clubSwing != nil) {
            let strobe = presenter.strobe
            // One word in the rail, as its other tools: "Strobe Effect" set the rail's width and ran
            // to both its edges (8 Dec 2026). The full name is still spoken, and is Share's.
            let making = strobe.state == .making
            list.append(GlassTool(
                id: "strobe", title: making ? "Making…" : "Strobe", symbol: .strobe,
                spokenTitle: making ? nil : "Strobe Effect", isOn: strobe.isOn
            ) { [viewModel, swing] in
                strobe.toggle(videoURL: swing.videoURL, frameRate: swing.frameRate) { viewModel.analysisForExport }
            })
        }
        list.append(GlassTool(id: "compare", title: "Compare", symbol: .compare) {
            viewModel.pause()
            presenter.comparePicker = true
        })
        // The clip's own sound, on or off for every swing (users' request, 5 Dec 2026)
        list.append(GlassTool(id: "sound", title: "Sound", symbol: soundOn ? .soundOn : .soundOff, isOn: soundOn) {
            soundOn.toggle()
            viewModel.isMuted = !soundOn
        })
        return list
    }

    /// One frame back, one forward, and the speed
    private var playbackGroup: some View {
        GlassControlGroup {
            Button { Task { await viewModel.stepBackward() } } label: {
                Image(symbol: .stepBack)
                    .frame(width: Design.Space.target, height: Design.Space.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Back one frame")
            Button { Task { await viewModel.stepForward() } } label: {
                Image(symbol: .stepForward)
                    .frame(width: Design.Space.target, height: Design.Space.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Forward one frame")
            if !isDrawing {
                speedButton
            }
        }
    }

    private var speedButton: some View {
        Group {
            Button(action: nextSpeed) {
                Text(StudioTransport.speedLabel(viewModel.playbackRate))
                    .font(Design.TextStyle.detailStrong)
                    .monospacedDigit()
                    .frame(minWidth: Design.Space.target, minHeight: Design.Space.target)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Playback speed \(StudioTransport.speedLabel(viewModel.playbackRate))")
            .accessibilityIdentifier("review.speed")
        }
    }

    private static let speeds: [Float] = [0.25, 0.5, 0.75, 1.0]

    private func nextSpeed() {
        let current = viewModel.playbackRate
        viewModel.setPlaybackRate(Self.speeds.first(where: { $0 > current + 0.001 }) ?? Self.speeds[0])
        UISelectionFeedbackGenerator().selectionChanged()
    }

    /// The swing's name, its club, and how it plays
    private var moreMenu: some View {
        Menu {
            Section(menuTitle) {
                Picker("Club", selection: Binding(
                    get: { swing.clubCategory },
                    set: { picked in
                        guard let picked else { return }
                        swing.clubCategory = picked
                        try? modelContext.save()
                    }
                )) {
                    ForEach(SimplifiedClubCategory.allCases, id: \.self) { category in
                        Text(category.displayName).tag(Optional(category))
                    }
                }
            }
            Toggle("Loop", isOn: Binding(get: { viewModel.isLooping }, set: { viewModel.isLooping = $0 }))
            if viewModel.canShowSwingOnly {
                Button(viewModel.showsWholeClip ? "Show the Swing Only" : "Show the Whole Clip") {
                    Task { await viewModel.toggleWholeClip() }
                }
            }
            // The analysis changes; a swing keeps the one it was given until it is asked again
            Section {
                Button("Analyse Again") { analyseAgain() }
                    .disabled(swing.isProcessing)
                    .accessibilityIdentifier("review.analyseAgain")
            }
        } label: {
            GlassRoundLabel(symbol: .more)
        }
        .accessibilityLabel("More")
        .accessibilityIdentifier("review.more")
    }

    /// "Swing 12 · Irons · Today 18:39"
    private var menuTitle: String {
        var parts = [swingNumber.map { "Swing \($0)" } ?? "Swing"]
        if let club = swing.club, !club.isEmpty { parts.append(SwingText.shortClubName(club)) }
        let calendar = Calendar.current
        let day: String = if calendar.isDateInToday(swing.recordedAt) {
            "Today"
        } else if calendar.isDateInYesterday(swing.recordedAt) {
            "Yesterday"
        } else {
            swing.recordedAt.formatted(.dateTime.day().month(.abbreviated))
        }
        parts.append("\(day) \(swing.recordedAt.formatted(date: .omitted, time: .shortened))")
        return parts.joined(separator: " · ")
    }

    // MARK: - Data

    /// What this swing shows, from the found swing, the path as drawn and the pose at address
    private var observations: SwingObservations? {
        SwingObservations.measure(
            swing: viewModel.clubSwing,
            path: viewModel.fullSmoothedTrail.compactMap { point in
                point.time.map { SwingObservations.PathPoint(position: point.point, time: $0, afterGap: point.afterGap, seen: point.seenForChecks) }
            },
            shoulder: viewModel.addressTrailShoulder,
            addressGrip: viewModel.addressGrip,
            view: viewModel.detectedCameraView,
            aspect: viewModel.displayAspectRatio,
            club: swing.club.flatMap(SimplifiedClubCategory.init(rawValue:)),
            leaving: viewModel.clubLeaving,
            isLeftHanded: UserPreferences.shared.handedness == .left,
            frameRate: swing.frameRate > 0 ? swing.frameRate : nil
        )
    }

    /// The system refuses a sheet while something else is being presented from the same place,
    /// and says nothing. The sheet then reports no place on the screen: take it down, and the
    /// handler above puts it up again. Three tries, so a real fault can't loop.
    private func putTheSheetBackIfItWasRefused() async {
        for _ in 0 ..< 3 {
            try? await Task.sleep(for: .milliseconds(900))
            guard !Task.isCancelled, sheetShown, !closing, !failed else { return }
            if ReviewLayout.sheetTop(reported: sheetTop) != nil { return }
            sheetShown = false
            try? await Task.sleep(for: .milliseconds(700))
        }
    }

    /// Analyses the swing again from its video. The screen reads the new analysis when the swing
    /// stops being marked as analysing (`scheduleReload`); if there is none, the earlier one stays
    /// and a line says so.
    private func analyseAgain() {
        guard !analysingAgain, !swing.isProcessing else { return }
        analysingAgain = true
        analyseAgainFailed = false
        noteDismissed = false
        let processor = services.videoProcessor
        Task {
            let outcome = await SwingReanalysis.run(swing, modelContext: modelContext, processor: processor)
            analysingAgain = false
            analyseAgainFailed = outcome == .failed
            if outcome != .gone {
                UINotificationFeedbackGenerator().notificationOccurred(outcome == .analysed ? .success : .error)
            }
        }
    }

    /// The golfer's answer to "which camera view was it?" (the findings ask when it wasn't
    /// recognised): the swing is analysed again with that view, shown as Analyse Again is.
    private func chooseView(_ view: DetectedCameraView) {
        guard !analysingAgain, !swing.isProcessing else { return }
        analysingAgain = true
        analyseAgainFailed = false
        noteDismissed = false
        let processor = services.videoProcessor
        Task {
            let outcome = await SwingReanalysis.changeView(of: swing, to: view, modelContext: modelContext, processor: processor)
            analysingAgain = false
            analyseAgainFailed = outcome == .failed
            if let outcome, outcome != .gone {
                UINotificationFeedbackGenerator().notificationOccurred(outcome == .analysed ? .success : .error)
            }
        }
    }

    private func scheduleReload() {
        reloadTask?.cancel()
        reloadTask = Task {
            try? await Task.sleep(for: .milliseconds(100))
            guard !Task.isCancelled else { return }
            viewModel.reloadAnalysisData()
        }
    }

    /// The sheet goes first: left up, it would hang over Swings for a moment after the screen had gone
    private func close() {
        closing = true
        if sheetShown {
            sheetShown = false
        } else {
            dismiss()
        }
    }
}

// MARK: - ReviewVideo

/// The video with every overlay on it, at exactly the size it is given. A tap plays or pauses.
private struct ReviewVideo: View {
    let viewModel: VideoPlayerViewModel
    let drawingState: DrawingState
    let size: CGSize
    /// The canvas owns every touch while drawing, and new lines snap to the joints and the ball
    let isDrawing: Bool
    /// Strobe Effect, when on and made
    var strobe: ReviewStrobe?
    /// Pinch to zoom: the video and every line over it are drawn into `zoom.rect(in: size)`
    var zoom = ReviewZoom()
    /// A double tap while zoomed goes back to 1×
    var onResetZoom: () -> Void = {}
    /// Where the plane lines' names may go, in the video's own space: below the top buttons
    var labelArea: CGRect = .infinite
    /// "Swing 12 · Irons · Today 18:39": which swing this is, for VoiceOver (and for the swipe's
    /// test, which must tell two swings apart)
    var swingName = ""

    var body: some View {
        let rect = zoom.rect(in: size)
        ZStack(alignment: .topLeading) {
            // The player's own view ignores touches; the tap is on the stack. Zoomed, it is drawn
            // larger than the view and the stack's clip keeps it inside.
            Color.clear
                .frame(width: size.width, height: size.height)
                .overlay(alignment: .topLeading) {
                    VideoPlayerView(player: viewModel.player)
                        .frame(width: rect.width, height: rect.height)
                        .offset(x: rect.minX, y: rect.minY)
                }

            if let strobe, strobe.isOn, let sprites = strobe.made {
                StrobeOverlayView(sprites: sprites, currentTime: viewModel.currentTime.seconds, videoRect: rect)
            }
            if viewModel.showSkeleton {
                SkeletonOverlayView(
                    keypoints: viewModel.currentFrameKeypoints,
                    videoSize: viewModel.overlayVideoSize,
                    videoRect: rect,
                    isVisible: true,
                    orientation: viewModel.videoOrientation,
                    cacheVersion: viewModel.cacheVersion
                )
            }
            if viewModel.showSpineAngle {
                SpineAngleOverlayView(keypoints: viewModel.currentFrameKeypoints, videoRect: rect)
            }
            if viewModel.showClubTrail {
                ClubTrailOverlayView(
                    fullSmoothedTrail: viewModel.fullSmoothedTrail,
                    currentFrame: viewModel.currentFrameNumber,
                    currentTime: viewModel.currentTime.seconds,
                    isPlaying: viewModel.isPlaying,
                    videoSize: viewModel.videoSize,
                    videoRect: rect,
                    isVisible: true,
                    fadeAfter: viewModel.clubSwing?.impact.time,
                    // One colouring, by speed, and no marks on it (the owner, 20 Nov 2026)
                    colorBySpeed: true
                )
            }
            // The swing plane only means something from behind
            if viewModel.detectedCameraView != .faceOn {
                AddressShaftLineView(
                    address: viewModel.clubSwing?.address,
                    hands: viewModel.clubSwing?.addressHands,
                    shoulder: viewModel.addressTrailShoulder,
                    videoSize: viewModel.overlayVideoSize,
                    videoRect: rect,
                    isVisible: viewModel.showSwingPlane,
                    // Named while paused; out of the way while the swing plays
                    labelOpacity: viewModel.isPlaying ? 0 : 1,
                    labelArea: labelArea
                )
            }
            DrawingCanvasView(
                state: drawingState, videoRect: rect, frameIndex: viewModel.currentFrameNumber,
                joints: isDrawing ? snapJoints(in: rect) : []
            )
        }
        .frame(width: size.width, height: size.height, alignment: .topLeading)
        .clipped()
        .contentShape(Rectangle())
        .gesture(taps, isEnabled: !isDrawing)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(swingName.isEmpty ? "Swing video" : "Swing video, \(swingName)")
        .accessibilityValue(isDrawing ? "Drawing" : viewModel.isPlaying ? "Playing" : "Paused")
        .accessibilityAddTraits(.isButton)
        .accessibilityHint(isDrawing ? "" : "Plays or pauses")
        .accessibilityIdentifier("review.video")
    }

    /// A tap plays or pauses. Zoomed, a double tap goes back to 1× (so a single tap waits a moment
    /// to be sure it is single); at 1× the single tap acts at once.
    private var taps: AnyGesture<Void> {
        let single = TapGesture().onEnded { viewModel.togglePlayPause() }
        guard zoom.isZoomed else { return AnyGesture(single) }
        let double = TapGesture(count: 2).onEnded { onResetZoom() }
        return AnyGesture(double.exclusively(before: single).map { _ in () })
    }

    /// What a new line can snap to: the body's joints on this frame, and the ball
    private func snapJoints(in rect: CGRect) -> [SnapJoint] {
        var joints = SnapJoint.joints(from: viewModel.currentFrameKeypoints, videoRect: rect)
        if let ball = viewModel.clubSwing?.address {
            joints.append(SnapJoint(name: "Ball", point: ball.denormalized(in: rect)))
        }
        return joints
    }
}

// MARK: - ReviewSheet

/// The sheet under the video: Play and the timeline always; one line of findings at rest; the
/// findings in full once it is pulled up. Layers, Share, Compare, Strike and the Tempo trainer
/// open from here, because this sheet is what is on top.
private struct ReviewSheet: View {
    @Bindable var viewModel: VideoPlayerViewModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let swing: RecordedSwing
    let observations: SwingObservations?
    @Bindable var presenter: ReviewPresenter
    @Binding var detent: PresentationDetent
    let restDetent: PresentationDetent
    /// 0 at rest, 1 once the sheet has risen 60 pt: the findings come in as it is pulled up
    let raise: Double
    /// Drawing: the sheet holds the drawing tools and nothing else
    let isDrawing: Bool
    /// Something about this swing's analysis the golfer should know, shown at rest
    let note: String?
    let offersHowToFilm: Bool
    /// Nil when the note stays: it is why no swing was found
    let onDismissNote: (() -> Void)?
    let thumbnails: [UIImage]
    let stills: ReviewStills
    @Binding var showPhaseMarkers: Bool
    @Bindable var drawingState: DrawingState
    /// The golfer's answer to which camera view it was; nil while the swing is being analysed
    let onChooseView: ((DetectedCameraView) -> Void)?
    let onTop: (CGFloat) -> Void

    @State private var scroll = ScrollPosition(edge: .top)
    /// This swing's tempo against the golfer's own swings: the line at rest and the findings both
    /// say what comes of it, so it is read here, once for both
    @State private var againstOwn: TempoAgainstOwn?
    @Environment(\.modelContext) private var modelContext

    /// What `againstOwn` is read for: again after another analysis, camera view or club
    private struct OwnKey: Equatable {
        let id: UUID
        let tempo: SwingObservations.Tempo?
        let view: DetectedCameraView
        let club: String?
    }

    private var atRest: Bool { detent == restDetent }

    var body: some View {
        VStack(spacing: 0) {
            if isDrawing {
                ReviewDrawPanel(drawingState: drawingState)
                    .padding(.horizontal, Design.Space.margin)
                    .padding(.top, 24)
            } else {
                timelineRow
                    .padding(.horizontal, Design.Space.margin)
                    .padding(.top, 22)
                findings
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .environment(\.colorScheme, .dark)
        .onGeometryChange(for: CGFloat.self) { proxy in
            proxy.frame(in: .global).minY
        } action: { newTop in
            onTop(newTop)
        }
        // Before the frame is drawn, not in a task after it: the line at rest would first say to keep
        // a swing it then has a tip for
        .onChange(of: OwnKey(id: swing.id, tempo: observations?.tempo, view: swing.cameraView, club: swing.club), initial: true) {
            againstOwn = observations?.tempo.map { TempoAgainstOwn.load(swing, tempo: $0, in: modelContext) }
        }
        .modifier(ReviewSheetPresentations(
            viewModel: viewModel, swing: swing, presenter: presenter,
            showPhaseMarkers: $showPhaseMarkers, drawingState: drawingState
        ))
    }

    /// One line at rest, with any note above it; the findings in full once pulled up
    private var findings: some View {
            ScrollView {
                VStack(alignment: .leading, spacing: Design.Space.gap) {
                    // Why no swing was found stays when the sheet is pulled up: nothing else says it
                    if let note, atRest || offersHowToFilm {
                        DesignNote(text: note, onDismiss: onDismissNote)
                    }
                    if let observations {
                        if atRest {
                            let written = SwingCoaching.written(for: observations, ownCue: againstOwn?.cue)
                            ReviewSummaryRow(
                                finding: ReviewSummary.finding(observations, focus: written.focus, offOwn: againstOwn?.cue != nil),
                                action: ReviewSummary.action(cue: written.cue, focus: written.focus)
                            ) {
                                detent = .medium
                            }
                        }
                        ReviewFindingsContent(
                            observations: observations, stills: stills, feelCall: swing.feelCall, swing: swing, againstOwn: againstOwn,
                            onChooseView: onChooseView
                        ) {
                            viewModel.pause()
                            presenter.tempoTrainer = true
                        }
                        .padding(.top, atRest ? 24 : 0)
                        // Under the fold at rest; it must not show through the home indicator's strip
                        .opacity(atRest ? raise : 1)
                        .allowsHitTesting(!atRest)
                        .accessibilityHidden(atRest)
                    } else {
                        switch ReviewRest.state(foundSwing: false, isProcessing: swing.isProcessing, hasReadAnalysis: viewModel.hasReadAnalysis, failed: swing.analysisFailure != nil) {
                        case .noSwing:
                            VStack(alignment: .leading, spacing: 2) {
                                // The note above says so, with the reason, when there is one
                                if note == nil {
                                    Text("No swing was found in this video.")
                                        .font(Design.TextStyle.detailStrong)
                                        .foregroundStyle(Design.Palette.text)
                                }
                                Text("The whole clip is shown. Tempo and the club path appear once a swing is found.")
                                    .font(Design.TextStyle.note)
                                    .foregroundStyle(Design.Palette.secondText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minHeight: Design.Space.target)
                            .accessibilityElement(children: .combine)
                            .accessibilityIdentifier("review.noSwing")
                            if offersHowToFilm {
                                Button("How to Film") {
                                    viewModel.pause()
                                    presenter.howToFilm = true
                                }
                                .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
                                .accessibilityIdentifier("review.howToFilm")
                            }
                        case .failed:
                            // Said once, and not tried again at every launch (audit A8, 1 Dec 2026)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("This swing's analysis didn't finish.")
                                    .font(Design.TextStyle.detailStrong)
                                    .foregroundStyle(Design.Palette.text)
                                Text("Choose Analyse Again from this swing's menu to try once more.")
                                    .font(Design.TextStyle.note)
                                    .foregroundStyle(Design.Palette.secondText)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .frame(minHeight: Design.Space.target)
                            .accessibilityIdentifier("review.failed")
                        case .analysing:
                            Text("Analysing…")
                                .font(Design.TextStyle.detail)
                                .foregroundStyle(Design.Palette.secondText)
                                .frame(minHeight: Design.Space.target)
                        case .reading, .findings:
                            // Nothing is known yet, so nothing is said: the line's space is kept
                            Color.clear
                                .frame(height: Design.Space.target)
                                .accessibilityHidden(true)
                        }
                    }
                }
                .padding(.horizontal, Design.Space.margin)
                .padding(.top, 8)
                .padding(.bottom, 28)
                .animation(reduceMotion ? nil : .snappy(duration: 0.25), value: atRest)
            }
            // With no swing found it scrolls at rest too: at the largest text the reason fills the
            // sheet, and How to Film is under it
            .scrollDisabled(atRest && !offersHowToFilm)
            .scrollPosition($scroll)
            // Back at rest the summary is what shows, wherever the findings were scrolled to
            .onChange(of: atRest) { _, resting in
                if resting { scroll.scrollTo(edge: .top) }
            }
    }

    private var timelineRow: some View {
        let markers = showPhaseMarkers ? StudioPhaseMarker.markers(for: viewModel) : []
        return HStack(alignment: .top, spacing: Design.Space.gap) {
            DesignPlayButton(isPlaying: viewModel.isPlaying) { viewModel.togglePlayPause() }
                .accessibilityIdentifier("review.play")

            ReviewTimeline(viewModel: viewModel, markers: markers, thumbnails: thumbnails)
        }
    }
}

// MARK: - ReviewSheetPresentations

/// Everything that opens over the review: Layers, Share, the compare picker and Compare, Strike,
/// the Tempo trainer and How to Film. They are presented from the findings sheet, because it is what is on top.
private struct ReviewSheetPresentations: ViewModifier {
    @Bindable var viewModel: VideoPlayerViewModel
    let swing: RecordedSwing
    @Bindable var presenter: ReviewPresenter
    @Binding var showPhaseMarkers: Bool
    @Bindable var drawingState: DrawingState

    func body(content: Content) -> some View {
        content
        .sheet(isPresented: $presenter.layers) {
            ReviewLayersSheet(
                showClubPath: $viewModel.showClubTrail,
                showBody: $viewModel.showSkeleton,
                showSwingPlane: $viewModel.showSwingPlane,
                showSpineAngle: $viewModel.showSpineAngle,
                showPhaseMarks: $showPhaseMarkers,
                drawingState: drawingState,
                hasClubPath: !viewModel.fullSmoothedTrail.isEmpty,
                hasBody: !viewModel.poseKeypoints.isEmpty,
                canShowSwingPlane: viewModel.detectedCameraView != .faceOn,
                hasPhases: !viewModel.keyPhaseFrames.isEmpty,
                onClose: { presenter.layers = false }
            )
            .presentationDetents([.medium, .large])
        }
        .sheet(isPresented: $presenter.share) {
            ShareSwingSheet(
                videoURL: swing.videoURL,
                analysisResult: viewModel.analysisForExport,
                showsClubPath: viewModel.showClubTrail,
                showsBody: viewModel.showSkeleton,
                showsPlane: viewModel.showSwingPlane,
                strobe: presenter.strobe,
                frameRate: swing.frameRate
            )
        }
        .sheet(isPresented: $presenter.comparePicker, onDismiss: {
            // Present only after the picker has gone; presenting during its dismissal is dropped
            if let other = presenter.pendingCompare {
                presenter.pendingCompare = nil
                presenter.compareWith = other
            }
        }) {
            CompareSwingPicker(excluding: swing, onPick: { presenter.pendingCompare = $0 }, onFilm: { presenter.wantsFilm = true })
        }
        .fullScreenCover(item: $presenter.compareWith) { other in
            CompareView(primary: swing, secondary: other)
        }
        .fullScreenCover(isPresented: $presenter.strike) {
            if let found = viewModel.clubSwing {
                ReviewStrikeCover(swing: swing, found: found) { presenter.strike = false }
            }
        }
        .fullScreenCover(isPresented: $presenter.tempoTrainer) {
            TempoTrainerView()
        }
        .sheet(isPresented: $presenter.howToFilm) {
            SetupGuideView(mode: .help) { presenter.howToFilm = false }
        }
    }
}

// MARK: - ReviewStrikeCover

/// Today's strike close-up, opened over the review with a way back. Its own screen is redrawn later.
private struct ReviewStrikeCover: View {
    let swing: RecordedSwing
    let found: SwingFinder.Swing
    let onClose: () -> Void

    var body: some View {
        ZStack(alignment: .topLeading) {
            Design.Palette.ground.ignoresSafeArea()
            VStack(spacing: Design.Space.tight) {
                HStack {
                    PlainRoundButton(symbol: .close, label: "Close the strike", action: onClose)
                        .accessibilityIdentifier("review.strike.close")
                    Spacer()
                    Text("Strike")
                        .font(Design.TextStyle.headline)
                        .foregroundStyle(Design.Palette.text)
                        .accessibilityAddTraits(.isHeader)
                    Spacer()
                    Color.clear.frame(width: Design.Space.target, height: Design.Space.target)
                }
                .padding(.horizontal, Design.Space.margin)
                StrikeSequenceView(
                    videoURL: swing.videoURL, impact: found.impact.time, ball: found.address,
                    frameRate: swing.frameRate
                )
            }
        }
        .environment(\.colorScheme, .dark)
    }
}


// MARK: - SwipeHint

/// A faint chevron at each side of the video where a swipe opens another swing: left for a newer
/// one, right for an older one, none at either end of the list (the owner, 29 Nov 2026). Shown
/// when a swing opens and gone after a few seconds; hidden from VoiceOver, whose "Newer swing"
/// and "Older swing" actions do the same.
struct SwipeHint: View {
    let newer: Bool
    let older: Bool
    let isShown: Bool

    static let shownFor: Double = 3
    /// Hidden from VoiceOver, except for the UI tests, which find views through the same tree
    private static let hiddenFromVoiceOver = !ProcessInfo.processInfo.arguments.contains("--uitesting")

    var body: some View {
        ZStack {
            if isShown {
                HStack {
                    if newer { chevron(.back, id: "review.swipeHint.newer", label: "Swipe right for a newer swing") }
                    Spacer(minLength: 0)
                    if older { chevron(.forward, id: "review.swipeHint.older", label: "Swipe left for an older swing") }
                }
                .padding(.horizontal, 10)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    private func chevron(_ symbol: Design.Symbol, id: String, label: String) -> some View {
        Image(symbol: symbol)
            .font(Design.TextStyle.sectionTitle)
            .foregroundStyle(Design.Palette.text.opacity(0.35))
            .shadow(color: Design.Palette.markEdge, radius: 3)
            .accessibilityIdentifier(id)
            .accessibilityLabel(label)
            .accessibilityHidden(Self.hiddenFromVoiceOver)
    }
}
