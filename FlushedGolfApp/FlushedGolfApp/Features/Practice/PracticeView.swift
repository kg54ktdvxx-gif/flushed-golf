// MARK: - PracticeView.swift

// FlushedGolf - The filming screen, full screen from Film in the bottom row
//
// Camera first. Pick the view and club, tap Start Session, walk to the ball. Every swing is
// detected, saved and replayed without touching the phone; the phone speaks so the golfer never
// needs to look at it from 4 m. Replaced the Capture chooser, which asked for method, angle,
// handedness and club before the camera even opened, and recorded one swing per tap
// (Docs/DESIGN.md, Design Audit Findings: "4 levels of choice before recording").
//
// Rebuilt on the design system in R5 of Docs/REDESIGN_PLAN_2026-11-19.md, as drawn in R3 ("Film"):
// the view and the club in one control at the top, the checks as chips on the picture, and a panel
// at the foot shaped like the review screen's sheet. While a session runs the panel shows the
// swings saved and the last tempo at 96 pt, to read from the mat.

import AVFoundation
import AVKit
import FlushedGolfCore
import SwiftData
import SwiftUI

// MARK: - PracticeView

struct PracticeView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.services) private var services
    @Environment(\.scenePhase) private var scenePhase
    @Environment(AppNavigation.self) private var navigation

    @State private var camera = CameraService()
    @State private var viewModel: CaptureViewModel?
    @State private var session = PracticeSessionController()
    @State private var level = DeviceLevelMonitor()

    @State private var conditions = FilmingConditions()
    private var startEnabled: Bool {
        cameraState == .running && viewModel?.selectedClubCategory != nil && !conditions.blocksStart
    }

    @State private var cameraState: CameraState = .starting
    @State private var isVisible = false
    @State private var showSetupGuide = false
    /// During a session the controls are folded to a chip and End (a tap on the picture)
    @State private var controlsFolded = false
    @State private var confirmEnd = false
    /// The readout of the session just ended (coach stage 2, 8 Dec 2026)
    @State private var showReadout = false
    @State private var readoutPreviews = SwingPreviewStore()
    @AppStorage(PracticeSessionController.HandsFree.key) private var handsFree = true
    /// A session is running but the camera has stopped handing over pictures: the app cannot see
    /// a swing, and says so (20 Nov 2026: it stayed "ready" and silent)
    @State private var cameraIsBlind = false
    /// The last start or stop asked of the camera; the next waits for it
    @State private var cameraWork: Task<Void, Never>?
    @AppStorage(PracticeSessionController.CallItFirst.key) private var callItFirst = true

    private enum CameraState: Equatable {
        case starting
        case running
        case denied
        case unavailable(String)
    }

    /// What a TV's LIVE pane says while there is no picture
    private var tvCameraHint: String {
        switch cameraState {
        case .starting, .running: "Starting the camera"
        case .denied: "Camera access is off. Turn it on in the iPhone's Settings."
        case let .unavailable(reason): reason
        }
    }

    var body: some View {
        ZStack {
            Design.Palette.ground.ignoresSafeArea()
            cameraLayer
                // During a session a tap on the picture folds the controls to a chip and End, and
                // a second tap brings them back; nothing folds by itself
                .contentShape(Rectangle())
                .onTapGesture {
                    guard session.isActive else { return }
                    withAnimation(.easeInOut(duration: 0.2)) { controlsFolded.toggle() }
                }
                .accessibilityAction(named: controlsFolded ? "Show the controls" : "Hide the controls") {
                    guard session.isActive else { return }
                    controlsFolded.toggle()
                }
            controlsLayer
            sessionOverlays
        }
        .onChange(of: session.isActive) { _, isActive in
            if !isActive { controlsFolded = false }
        }
        .animation(.easeInOut(duration: 0.25), value: session.replaySwing?.id)
        .animation(.easeInOut(duration: 0.25), value: session.awaitingCall?.id)
        .animation(.easeInOut(duration: 0.2), value: session.state)
        // Any tap brings back the golfer's brightness if the session dimmed the screen
        .simultaneousGesture(TapGesture().onEnded { ScreenDimmer.shared.touched() })
        .task { await setUp() }
        .onAppear {
            isVisible = true
            level.start()
            conditions.start()
            resumeCameraIfNeeded()
        }
        .onDisappear {
            isVisible = false
            TVDisplayModel.shared.reset()
            level.stop()
            conditions.stop()
            ScreenDimmer.shared.stop()
            Task { await pauseForBackground() }
        }
        .onChange(of: scenePhase) { _, phase in
            // iOS keeps a brightness the app set after the app has gone: it is put back first
            if phase != .active { ScreenDimmer.shared.stop() }
            if phase == .active, session.isActive { ScreenDimmer.shared.sessionStarted() }
            if phase == .background { Task { await pauseForBackground() } }
            if phase == .active, isVisible { resumeCameraIfNeeded() }
        }
        .onChange(of: viewModel?.isRecording ?? false) { _, isRecording in
            TVTrace.note(isRecording ? "recording.start" : "recording.stop")
            session.recordingChanged(isRecording: isRecording)
        }
        .modifier(AddressWatch(viewModel: viewModel, session: session))
        .onChange(of: viewModel?.lastProcessedSwing?.id) { _, id in
            guard id != nil, let swing = viewModel?.lastProcessedSwing else { return }
            TVTrace.note("swing.saved", "\(swing.id)")
            session.swingSaved(swing, modelContext: modelContext)
        }
        #if DEBUG
        .overlay(alignment: .topTrailing) { DebugFakeSwingButton(session: session, viewModel: viewModel) }
        #endif
        .sheet(isPresented: $showReadout) {
            // The swings the session kept, newest first as Swings shows them
            let kept = session.savedSwings.filter { $0.modelContext != nil && !$0.isDeleted }.sorted { $0.recordedAt > $1.recordedAt }
            let shown = SwingSession(tiles: kept.map { SwingSession.Tile(swing: $0, number: 0) })
            SessionReadoutSheet(swings: kept, when: "\(shown.dayTitle) · \(shown.timeRange)", previews: readoutPreviews)
        }
        .sheet(isPresented: $showSetupGuide) {
            SetupGuideView(mode: .help) { showSetupGuide = false }
        }
        // It asks once: a stray tap from the mat or a pocket would otherwise end the session
        .alert("End the Session?", isPresented: $confirmEnd) {
            Button("End Session") {
                guard let viewModel else { return }
                Task { await session.end(viewModel: viewModel, modelContext: modelContext) }
            }
            // Not marked as the alert's main button: the system would fill it with the accent and
            // write on it in white, which is too faint to read (about 2:1)
            Button("Keep Filming", role: .cancel) {}
        } message: {
            Text(PracticeText.saved(session.savedSwings.count))
        }
        // While this screen is up, a connected TV shows the live picture and each swing (TVDisplay.swift)
        .background(TVBridge(session: session, viewModel: viewModel, cameraRunning: cameraState == .running, cameraHint: tvCameraHint))
        // The phone is on a tripod: its volume buttons and an AirPods click act on the last swing.
        // Only during a session, so the buttons change the volume as usual the rest of the time.
        .modifier(HandsFreeButtons(isEnabled: session.isActive && handsFree, click: {
            session.airPodsClick(modelContext: modelContext)
        }, first: {
            session.firstButton(modelContext: modelContext)
        }, second: {
            session.secondButton(modelContext: modelContext)
        }))
        .modifier(CameraEventLog())
        .onChange(of: session.isActive) { _, isActive in logSession(isActive: isActive) }
        .onChange(of: viewModel?.golferOutOfSight ?? false) { _, isOut in session.golferOutOfSight(isOut) }
        .modifier(SpokenWatch(session: session, viewModel: viewModel, cameraIsBlind: cameraIsBlind, saysFraming: saysFraming, level: level))
        // While the camera is on, check each second that pictures are still arriving
        .task(id: cameraState == .running) { await watchForABlindCamera() }
        .statusBarHidden(session.isActive)
        .persistentSystemOverlays(session.isActive ? .hidden : .automatic)
        .environment(\.colorScheme, .dark)
    }

    /// The framing is said aloud before a session, while the picture is what the golfer is looking at
    private var saysFraming: Bool {
        guard cameraState == .running, !cameraIsBlind, isVisible, scenePhase == .active else { return false }
        // Not after a session either: the golfer is walking back through the picture then
        return !session.isActive && session.finishedSummary == nil && !showSetupGuide && !showReadout
    }

    // MARK: - A camera that sends nothing

    private func logSession(isActive: Bool) {
        guard !Self.fakesCamera || Self.filmFromFile != nil else { return }
        let camera = camera
        Task { FilmLog.note("session \(isActive ? "started" : "ended")\n  " + (await camera.diagnostics())) }
    }

    /// On 20 Nov 2026 a session ran for 90 s with no picture reaching the app, and the screen said
    /// "ready" throughout. This says so instead, within a few seconds.
    private func watchForABlindCamera() async {
        cameraIsBlind = false
        guard cameraState == .running, !Self.fakesCamera else { return }
        let camera = camera
        // Give the camera a moment to start before judging it
        try? await Task.sleep(for: .seconds(2))
        var last = camera.deliveredVideoFrames
        var quiet = 0
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(1))
            if Task.isCancelled { break }
            let now = camera.deliveredVideoFrames
            quiet = now == last ? quiet + 1 : 0
            last = now
            // Not while the app is in the background or another screen covers this one: the
            // camera is off then, on purpose
            guard isVisible, scenePhase == .active else {
                quiet = 0
                continue
            }
            if quiet == 3 {
                FilmLog.note("no frames for 3 s\n  " + (await camera.diagnostics()))
            }
            // Outside a session there is nothing to lose: say so, with the way to try again. A
            // camera that stopped during one comes here too, once it has ended.
            if quiet >= 3, !session.isActive {
                cameraState = .unavailable("The camera isn't sending pictures.")
                return
            }
            cameraIsBlind = quiet >= 3
        }
    }

    // MARK: - Camera

    @ViewBuilder
    private var cameraLayer: some View {
        switch cameraState {
        case .running:
            if let captureSession = viewModel?.captureSession {
                CameraPreview(session: captureSession)
                    .ignoresSafeArea()
            } else {
                #if DEBUG
                    // `--fake-camera`: a still picture where the camera's would be
                    if Self.fakesCamera {
                        Image("setup-address")
                            .resizable()
                            .scaledToFill()
                            .frame(minWidth: 0, maxWidth: .infinity, minHeight: 0, maxHeight: .infinity)
                            .clipped()
                            .ignoresSafeArea()
                            .accessibilityHidden(true)
                    }
                #endif
            }
        case .starting:
            ProgressView()
                .tint(Design.Palette.text)
                .controlSize(.large)
        case .denied:
            DesignEmptyState(
                symbol: .film,
                title: "Camera Access Is Off",
                message: "Flushed Golf records your swings with the camera. Turn it on in Settings."
            ) {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary))
            }
        case let .unavailable(detail):
            DesignEmptyState(
                symbol: .warning,
                title: "Camera Unavailable",
                message: "The camera could not start. Close any other app using it and try again."
            ) {
                Button("Try Again") { Task { await retryCamera() } }
                    .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary))
            }
            .accessibilityHint(detail)
        }
    }

    /// The camera is there, or on its way: the screen has its controls. Without it the screen
    /// says why and offers only the way out.
    private var hasCamera: Bool {
        cameraState == .running || cameraState == .starting
    }

    // MARK: - Controls

    /// Only filming: close, the view and club, and help at the top; the checks under them; one
    /// panel at the foot. Tempo Trainer, the TV help and Settings are on Swings.
    private var controlsLayer: some View {
        VStack(spacing: 0) {
            if !(session.isActive && controlsFolded) {
                topRow
            }
            if hasCamera, !session.isActive {
                SetupChecks(level: level, viewModel: viewModel, conditions: conditions)
                    .padding(.top, Design.Space.gap)
            }
            if session.isActive {
                sessionNotes
                    .padding(.top, Design.Space.gap)
            }
            Spacer(minLength: 0)
            if hasCamera {
                // Fixed controls over the picture: their words grow with the text size, then hold,
                // so the panel never takes the picture away
                Group {
                    if session.isActive { runningPanel } else { idlePanel }
                }
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
            }
        }
    }

    private var topRow: some View {
        HStack(spacing: Design.Space.tight) {
            if session.isActive {
                // What was chosen, said once; it can't be changed with a session running
                GlassMenuLabel(title: setupTitle, opens: false)
                    .frame(maxWidth: .infinity)
                    .accessibilityLabel("View and club")
                    .accessibilityValue(setupTitle)
            } else if hasCamera {
                GlassRoundButton(symbol: .close, label: "Close camera") { navigation.showSwings() }
                Spacer(minLength: 0)
                setupMenu
                Spacer(minLength: 0)
                GlassRoundButton(symbol: .help, label: "How to film") { showSetupGuide = true }
            } else {
                PlainRoundButton(symbol: .close, label: "Close camera") { navigation.showSwings() }
                Spacer(minLength: 0)
            }
        }
        .padding(.horizontal, Design.Space.margin)
        .padding(.top, Design.Space.tight)
    }

    /// Which side the camera is on, and the club: one control, both choices a tap away
    private var setupMenu: some View {
        Menu {
            Picker("View", selection: angleBinding) {
                Text("From Behind").tag(DetectedCameraView.downTheLine)
                Text("Face On").tag(DetectedCameraView.faceOn)
            }
            Picker("Club", selection: clubBinding) {
                ForEach(SimplifiedClubCategory.allCases, id: \.self) { club in
                    Text(club.displayName).tag(Optional(club))
                }
            }
            // The session's two switches: they change rarely, so they live here rather than over
            // the picture (the owner, 25 Nov 2026: the panel hid the feet and the ball)
            Section("Session") {
                Toggle(isOn: $handsFree) {
                    Text("Hands-Free Buttons")
                    Text("Volume down or an AirPods click replays the last swing. Volume up keeps it.")
                }
                .accessibilityIdentifier("practice.handsFree")
                Toggle(isOn: $callItFirst) {
                    Text("Call It First")
                    Text("Say whether each swing felt good before you see it. An AirPods click skips the question.")
                }
                .accessibilityIdentifier("practice.callItFirst")
            }
        } label: {
            GlassMenuLabel(title: setupTitle)
        }
        .accessibilityLabel("View and club")
        .accessibilityValue(setupTitle)
        .accessibilityIdentifier("practice.setup")
    }

    private var setupTitle: String {
        PracticeText.setup(faceOn: viewModel?.selectedCameraAngle == .faceOn, club: viewModel?.selectedClubCategory)
    }

    /// Over the camera during a session: the question before a replay, then the replay
    @ViewBuilder
    private var sessionOverlays: some View {
        if let swing = session.awaitingCall {
            CallItFirstOverlay(
                number: PracticeSessionController.numberToday(of: swing, modelContext: modelContext),
                showsButtonHint: handsFree,
                onCall: { session.call($0, modelContext: modelContext) }
            )
            .id(swing.id)
            .transition(.opacity)
            .zIndex(2)
        }
        if let swing = session.replaySwing {
            PracticeReplayOverlay(
                swing: swing,
                onKeep: { session.replaySwing = nil },
                onDelete: { session.delete(swing, modelContext: modelContext) }
            )
            // "Again" from the hands-free buttons starts the replay over
            .id("\(swing.id)-\(session.replayAgainCount)")
            .transition(.opacity)
            .zIndex(2)
        }
    }

    // MARK: - Panels

    /// Before a session: the TV switch while a TV is connected, what the last session saved, and
    /// one Start
    /// Only what starts a session, over a picture that shows through: the switches are in the
    /// view-and-club menu (the owner, 25 Nov 2026: the panel covered the feet and the ball)
    private var idlePanel: some View {
        DesignPanel(seeThrough: true) {
            // Only while a TV is connected, as Apple's scene accessory example does
            if TVDisplayModel.shared.isAvailable {
                TVToggle()
            }
            if let saved = session.finishedSummary, saved > 0 {
                HStack(spacing: Design.Space.gap) {
                    Image(symbol: .check)
                        .font(Design.TextStyle.body.weight(.semibold))
                        .foregroundStyle(Design.Palette.accent)
                        .accessibilityHidden(true)
                    Text(PracticeText.finished(saved: saved, calledGood: session.calledGood, reps: session.focus == nil ? nil : (session.repsMet, session.repsJudged)))
                        .font(Design.TextStyle.headline)
                        .foregroundStyle(Design.Palette.text)
                    Spacer(minLength: 0)
                    if CoachPreview.offersCoachScreens {
                        Button("Readout") { showReadout = true }
                            .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
                            .accessibilityLabel("The session's readout")
                            .accessibilityIdentifier("practice.readout")
                    }
                    Button("View") {
                        session.finishedSummary = nil
                        navigation.showSwings()
                    }
                    .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
                    .accessibilityLabel("View the swings")
                    .accessibilityIdentifier("practice.viewSaved")
                }
            }
            // After the session (a trial, 28 Nov 2026): the swings held back are analysed now
            if AnalysisPacing.shared.batchTotal > 0 {
                let pacing = AnalysisPacing.shared
                VStack(alignment: .leading, spacing: 6) {
                    Text("Analysing swing \(min(pacing.batchDone + 1, pacing.batchTotal)) of \(pacing.batchTotal)")
                        .font(Design.TextStyle.body)
                        .foregroundStyle(Design.Palette.text)
                    ProgressView(value: Double(pacing.batchDone), total: Double(pacing.batchTotal))
                        .tint(Design.Palette.accent)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("practice.analysisQueue")
            }
            Button {
                guard let viewModel else { return }
                session.start(viewModel: viewModel, focus: TrainingFocusStore.active(in: modelContext)?.focus)
            } label: {
                Label("Start Session", symbol: .film)
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DesignCapsuleButtonStyle())
            .disabled(!startEnabled)
            .accessibilityIdentifier("practice.start")

            // The first swing is a practice swing: the phone checks the club stays in the picture
            Button {
                guard let viewModel else { return }
                session.start(viewModel: viewModel, practiceSwingFirst: true, focus: TrainingFocusStore.active(in: modelContext)?.focus)
            } label: {
                Text("Check With a Practice Swing")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary))
            .disabled(!startEnabled)
            .accessibilityIdentifier("practice.check")
        }
    }

    /// While a session runs: the swings saved and the last tempo, big enough to read from the
    /// mat, what the phone is waiting for, and the way to stop
    /// One slim bar over a picture that shows through (the owner, 25 Nov 2026: the panel hid the
    /// feet and the ball): the swings saved and the last tempo, still read from the mat, what the
    /// phone is waiting for, and End. A tap on the picture folds it to a chip and End.
    @ViewBuilder
    private var runningPanel: some View {
        let count = session.savedSwings.count
        if controlsFolded {
            HStack(spacing: Design.Space.tight) {
                GlassChip(text: "\(count) saved · " + stateText + (PracticeText.rateChip(viewModel?.filmingFrameRate ?? PracticeText.fullFrameRate).map { " · " + $0 } ?? ""), tint: stateTint)
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel(PracticeText.saved(count) + " " + stateText)
                    .accessibilityIdentifier("practice.state")
                Spacer(minLength: 0)
                endButton
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.bottom, Design.Space.tight)
        } else {
            DesignPanel(spacing: 0, seeThrough: true) {
                // One row: the count with what it counts and what the phone waits for beside it,
                // the last tempo, and End
                HStack(alignment: .center, spacing: Design.Space.gap) {
                    Text("\(count)")
                        .font(Design.TextStyle.large)
                        .monospacedDigit()
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .foregroundStyle(Design.Palette.text)
                        .accessibilityLabel("\(count) " + (count == 1 ? "swing saved" : "swings saved"))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(count == 1 ? "swing saved" : "swings saved")
                            .font(Design.TextStyle.detail)
                            .foregroundStyle(Design.Palette.secondText)
                            .accessibilityHidden(true)
                        Text(stateText)
                            .font(Design.TextStyle.headline)
                            .foregroundStyle(stateTint)
                            .lineLimit(2)
                            .fixedSize(horizontal: false, vertical: true)
                            .accessibilityAddTraits(.updatesFrequently)
                            .accessibilityIdentifier("practice.state")
                    }
                    Spacer(minLength: 0)
                    if let tempo = PracticeText.lastTempo(session.savedSwings) {
                        DesignBigNumber(value: tempo, label: "last tempo", font: Design.TextStyle.large)
                    }
                    endButton
                }
            }
        }
    }

    private var stateText: String {
        PracticeText.state(recording: session.state == .recording, pictureCheck: session.pictureCheck)
    }

    private var stateTint: Color {
        session.state == .recording ? Design.Palette.impact : Design.Palette.accent
    }

    /// End asks first: a stray tap from the mat or a pocket would otherwise end the session
    private var endButton: some View {
        Button("End") { confirmEnd = true }
            .buttonStyle(DesignCapsuleButtonStyle(kind: .secondary, compact: true))
            .accessibilityLabel("End Session")
            .accessibilityIdentifier("practice.endSession")
    }

    /// During a session, what was in the panel's notes, now at the top beside the other checks
    @ViewBuilder
    private var sessionNotes: some View {
        VStack(spacing: Design.Space.tight) {
            if let rate = PracticeText.rateChip(viewModel?.filmingFrameRate ?? PracticeText.fullFrameRate) {
                GlassChip(text: rate, symbol: .warning, tint: Design.Palette.top)
                    .accessibilityIdentifier("practice.frameRate")
            }
            if cameraIsBlind {
                GlassChip(text: "The camera isn't sending pictures. End, close Film and open it again.", symbol: .warning, tint: Design.Palette.top)
                    .accessibilityIdentifier("practice.blind")
            }
            // Waiting for a swing it can't see: say so (the voice says it too, once)
            if viewModel?.golferOutOfSight == true, session.state == .ready, !cameraIsBlind {
                GlassChip(text: PracticeText.outOfSight, symbol: .warning, tint: Design.Palette.top)
                    .accessibilityIdentifier("practice.outOfSight")
            }
            if session.notSaved > 0 {
                GlassChip(text: PracticeText.notSaved(session.notSaved), symbol: .warning, tint: Design.Palette.top)
                    .accessibilityIdentifier("practice.notSaved")
            }
            if let verdict = session.pictureVerdict {
                // A tick in green when the whole swing is in; the warning otherwise
                GlassChip(
                    text: PracticeText.picture(verdict),
                    symbol: verdict == .inFrame ? .check : .warning,
                    tint: verdict == .inFrame ? Design.Palette.accent : Design.Palette.top
                )
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("practice.picture")
            }
        }
        .padding(.horizontal, Design.Space.margin)
    }

    // MARK: - Choices

    private var clubBinding: Binding<SimplifiedClubCategory?> {
        Binding(
            get: { viewModel?.selectedClubCategory ?? .driver },
            set: { viewModel?.selectedClubCategory = $0 }
        )
    }

    private var angleBinding: Binding<DetectedCameraView> {
        Binding(
            get: { viewModel?.selectedCameraAngle == .faceOn ? .faceOn : .downTheLine },
            set: { newValue in
                viewModel?.selectedCameraAngle = newValue
                UserDefaults.standard.set(newValue.rawValue, forKey: "lastCameraAngle")
            }
        )
    }

    // MARK: - Lifecycle

    private func setUp() async {
        guard viewModel == nil else { return }
        let newViewModel = CaptureViewModel(
            cameraService: camera,
            metadataExtractor: MetadataExtractor(),
            thumbnailGenerator: ThumbnailGenerator(),
            modelContext: modelContext,
            services: services
        )
        // Nothing records until Start session
        newViewModel.triggerMode = .manual
        if newViewModel.selectedClubCategory == nil {
            newViewModel.selectedClubCategory = .driver
        }
        let savedAngle = UserDefaults.standard.string(forKey: "lastCameraAngle")
        newViewModel.selectedCameraAngle = savedAngle == DetectedCameraView.faceOn.rawValue ? .faceOn : .downTheLine
        viewModel = newViewModel

        #if DEBUG
            if Self.fakesCamera {
                cameraState = .running
                if let movie = Self.filmFromFile {
                    await newViewModel.startCamera(fromFile: movie.url, speed: movie.speed, looks: movie.looks)
                    newViewModel.showPoseOverlay = true
                }
                return
            }
        #endif

        guard await Self.cameraPermissionGranted() else {
            cameraState = .denied
            return
        }
        // Asked before the camera starts, so the answer is known when the microphone is added.
        // A "no" is fine: swings record without sound.
        await Self.askForMicrophoneOnce()
        FilmAudio.activate()
        await newViewModel.startCamera()
        if newViewModel.captureSession != nil, newViewModel.error == nil {
            let opened = camera
            Task { FilmLog.note("camera opened (\(Self.buildName))\n  " + (await opened.diagnostics())) }
            cameraState = .running
            // The body in the picture, for the framing check
            newViewModel.showPoseOverlay = true
        } else {
            FilmLog.note("camera could not start: \(newViewModel.error ?? "no reason given")")
            cameraState = .unavailable(newViewModel.error ?? "The camera could not start.")
            newViewModel.error = nil
        }
    }

    private func retryCamera() async {
        viewModel?.cleanup()
        viewModel = nil
        camera = CameraService()
        cameraState = .starting
        await setUp()
    }

    #if DEBUG
        /// Development only (`--fake-camera`): the simulator has no camera, so the screen says
        /// "Camera Unavailable" and none of its other states can be looked at or tested there.
        /// With this option it behaves as if the camera were running, over a still picture;
        /// with `--tv-fake-swing` as well, a session can be walked through to the replay.
        static let fakesCamera = ProcessInfo.processInfo.arguments.contains("--fake-camera")

        /// Development only (`--film-from <movie> [--film-speed 0.25] [--film-looks <track>]`, with
        /// `--fake-camera`): a movie filmed upright on a phone plays into the camera service in
        /// place of the camera. `--film-looks` gives the looks saved for it (`LiveSwingTrack`),
        /// for the simulator, where the pose check can't run.
        static let filmFromFile: (url: URL, speed: Double, looks: URL?)? = {
            let arguments = ProcessInfo.processInfo.arguments
            func value(after flag: String) -> String? {
                guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
                return arguments[index + 1]
            }
            guard let movie = value(after: "--film-from") else { return nil }
            let speed = value(after: "--film-speed").flatMap(Double.init) ?? 1
            return (URL(fileURLWithPath: movie), speed, value(after: "--film-looks").map { URL(fileURLWithPath: $0) })
        }()
    #else
        static let fakesCamera = false
        static let filmFromFile: (url: URL, speed: Double, looks: URL?)? = nil
    #endif

    private func resumeCameraIfNeeded() {
        guard cameraState == .running, !Self.fakesCamera else { return }
        let camera = camera
        let earlier = cameraWork
        // One at a time and in order: leaving and coming straight back must end with the camera on
        cameraWork = Task {
            await earlier?.value
            FilmAudio.activate()
            await camera.startAndWait()
        }
    }

    /// Leaving the tab or the app: save a swing in progress, disarm, and stop the camera.
    private func pauseForBackground() async {
        if let viewModel, session.isActive {
            await session.end(viewModel: viewModel, modelContext: modelContext)
        } else {
            // The framing may be being said: stopped here, not cut off by the sound going off under it
            session.voice.deactivate()
        }
        // A camera that stopped sending pictures is "unavailable" on the screen, but still on
        switch cameraState {
        case .running, .unavailable: break
        case .starting, .denied: return
        }
        guard !Self.fakesCamera else { return }
        let camera = camera
        let earlier = cameraWork
        cameraWork = Task {
            await earlier?.value
            await camera.stopAndWait()
            FilmAudio.deactivate()
        }
    }

    private static func askForMicrophoneOnce() async {
        if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
            _ = await AVCaptureDevice.requestAccess(for: .audio)
        }
    }

    /// "1.0 (12)", for the film log
    private static var buildName: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "version \(version) (\(build))"
    }

    private static func cameraPermissionGranted() async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: true
        case .notDetermined: await AVCaptureDevice.requestAccess(for: .video)
        default: false
        }
    }
}

// MARK: - PracticeText

/// What the filming screen says, worked out apart from the views
enum PracticeText {
    /// During a session, when the camera has found nobody in the picture for a few seconds
    static let outOfSight = "The camera can't see you. Stand where your whole swing is in the picture."

    /// What the phone is doing or waiting for, during a session
    static func state(recording: Bool, pictureCheck: PracticeSessionController.PictureCheck?) -> String {
        if recording { return "Recording" }
        switch pictureCheck {
        case .waiting: return "Make a practice swing"
        case .checking: return "Checking the picture"
        case nil: return "Address the ball and swing"
        }
    }

    /// What a practice swing showed: whether the club stayed in the picture. Shown and spoken.
    ///
    /// Said once. Whatever the verdict, the swings that follow are filmed and kept (the owner,
    /// 22 Nov 2026): until then a club that left the picture asked for another practice swing,
    /// and every swing made while it kept asking was taken for one and removed.
    static func picture(_ verdict: ClubInFrame) -> String {
        func place(_ side: ClubInFrame.Side) -> String { side.place }
        switch verdict {
        case .inFrame:
            return "Your whole swing is in the picture."
        case let .onlyJust(side):
            return "Your club only just stays in the picture \(place(side)). Moving the phone back a little would be safer."
        case let .out(sides):
            return "Your club left the picture \(place(sides.first ?? .top)). Move the phone back if you can."
        case .noClub:
            return "The club couldn't be followed."
        }
    }

    /// After a session: "5 swings saved", and how many the golfer called good when they called any
    /// With a training focus, how many reps counted of those judged: "10 swings saved · 7 of 9 counted"
    static func finished(saved: Int, calledGood: Int, reps: (met: Int, judged: Int)? = nil) -> String {
        var line = saved == 1 ? "1 swing saved" : "\(saved) swings saved"
        if calledGood > 0 { line += " · \(calledGood) called good" }
        if let reps, reps.judged > 0 { line += " · \(reps.met) of \(reps.judged) counted" }
        return line
    }

    /// "From Behind · Irons": the view and the club, on the one control that sets both
    static func setup(faceOn: Bool, club: SimplifiedClubCategory?) -> String {
        (faceOn ? "Face On" : "From Behind") + " · " + (club ?? .driver).displayName
    }

    /// The full frame rate: below it the phone's heat has slowed the camera
    static let fullFrameRate: Double = 240

    /// Said once when the phone's heat changes the camera's rate during a session (the owner,
    /// 25 Nov 2026: "The user needs to hear if the phone is heating up and switching fps").
    /// Nil when nothing need be said.
    ///
    /// The camera holds 240 at iOS's first heat level (the owner, 29 Nov 2026: "prefer not to drop
    /// fps when possible"), so a step down is always the serious level or above, and is said, with
    /// what helps (out of its case, in the shade). On 25 Nov in the sun the first level came
    /// 2 min 55 s after the camera opened and the serious one 9 min 15 s in; users found a warning
    /// at the first level came "very quickly" (28 Nov). It says the phone is cooling or has cooled
    /// only after it `warned` that it was hot, and the caller remembers that.
    static func heatLine(rate: Double, previous: Double, warned: Bool) -> String? {
        let now = Int(rate.rounded())
        guard now > 0, now != Int(previous.rounded()) else { return nil }
        if rate > previous {
            guard warned else { return nil }
            return rate >= fullFrameRate
                ? "Your phone has cooled. Filming at \(now) frames a second again."
                : "Your phone is cooling. Filming at \(now) frames a second."
        }
        if rate >= 100 {
            return "Your phone is hot, so it's filming at \(now) frames a second. Take it out of its case and shade it between swings."
        }
        return "Your phone is very hot, so it's filming at \(now) frames a second. Let it cool in the shade before filming more."
    }

    /// The chip while heat has slowed the camera; nil at the full rate (held at the first heat
    /// level, so a slower rate means the phone is hot)
    static func rateChip(_ rate: Double) -> String? {
        let now = Int(rate.rounded())
        guard now > 0, rate < fullFrameRate else { return nil }
        return "Filming at \(now) fps · " + (now >= 100 ? "phone hot" : "phone very hot")
    }

    /// The newest swing's tempo. A swing just saved is still being analysed: until it has been,
    /// the swing before it stays up. A swing that has been analysed and has no tempo (no swing
    /// was found in it, or its analysis failed) shows none: until 22 Nov 2026 the number of an
    /// earlier swing stayed up under "last tempo" as if it were this one's.
    static func lastTempo(_ swings: [RecordedSwing]) -> String? {
        for swing in swings.reversed() {
            if let ratio = swing.decodedMetrics?.tempoRatio, ratio.isFinite, ratio > 0 {
                return SwingText.tempo(Double(ratio))
            }
            guard swing.isProcessing else { return nil }
        }
        return nil
    }

    /// The chip once a swing could not be saved
    static func notSaved(_ count: Int) -> String {
        count == 1 ? "1 swing wasn't saved" : "\(count) swings weren't saved"
    }

    /// Under "End the Session?"
    static func saved(_ count: Int) -> String {
        count == 0 ? "No swings saved yet." : count == 1 ? "1 swing saved." : "\(count) swings saved."
    }
}

// MARK: - HandsFreeButtons

/// The phone's volume buttons and an AirPods click, while the camera runs. On its own so the
/// compiler is told which of the system's several forms of this is meant.
/// Writes what the system says about the camera to the log file, where it can be read off the
/// phone afterwards: nothing recorded it when filming saw no pictures on 20 Nov 2026.
private struct CameraEventLog: ViewModifier {
    private static let center = NotificationCenter.default

    func body(content: Content) -> some View {
        content
            .onReceive(Self.center.publisher(for: AVCaptureSession.wasInterruptedNotification), perform: interrupted)
            .onReceive(Self.center.publisher(for: AVCaptureSession.interruptionEndedNotification), perform: interruptionEnded)
            .onReceive(Self.center.publisher(for: AVCaptureSession.runtimeErrorNotification), perform: failed)
            .onReceive(Self.center.publisher(for: AVCaptureSession.didStopRunningNotification), perform: stopped)
            .onReceive(Self.center.publisher(for: AVCaptureSession.didStartRunningNotification), perform: started)
    }

    private func interrupted(_ note: Notification) {
        let reason: String
        if let value = note.userInfo?[AVCaptureSessionInterruptionReasonKey] as? Int {
            reason = String(value)
        } else {
            reason = "unknown"
        }
        FilmLog.note("camera interrupted, reason " + reason)
    }

    private func interruptionEnded(_ note: Notification) {
        FilmLog.note("camera interruption ended")
    }

    private func failed(_ note: Notification) {
        let error = note.userInfo?[AVCaptureSessionErrorKey] as? NSError
        FilmLog.note("camera runtime error: " + (error?.description ?? "unknown"))
    }

    private func stopped(_ note: Notification) {
        FilmLog.note("camera stopped running")
    }

    private func started(_ note: Notification) {
        FilmLog.note("camera started running")
    }
}

/// The phone's heat changed the camera's rate: said once during a session (the owner, 25 Nov
/// 2026), and shown as a chip by the screen
private struct HeatWatch: ViewModifier {
    let session: PracticeSessionController
    let viewModel: CaptureViewModel?

    func body(content: Content) -> some View {
        content
            .onChange(of: viewModel?.filmingFrameRate ?? PracticeText.fullFrameRate) { _, rate in
                session.filmingRateChanged(to: rate)
            }
        #if DEBUG
            // `--fake-heat`: during a session the phone warms (240 held), then is hot (120), then cools to 240,
            // four seconds apart, so the voice and the chip can be checked without a hot phone
            .task(id: session.isActive) {
                guard session.isActive, ProcessInfo.processInfo.arguments.contains("--fake-heat"), let viewModel else { return }
                for tier in [ThermalAdaptationService.ThermalTier.fair, .serious, .nominal] {
                    try? await Task.sleep(for: .seconds(4))
                    guard !Task.isCancelled else { return }
                    await viewModel.applyHeat(tier, frameRate: tier.recommendedFrameRate)
                }
            }
        #endif
    }
}

/// What Film says aloud besides each swing's own line: the heat, what went wrong, and the framing
/// before a session. One modifier, as the screen's body is long for the type-checker.
private struct SpokenWatch: ViewModifier {
    let session: PracticeSessionController
    let viewModel: CaptureViewModel?
    let cameraIsBlind: Bool
    let saysFraming: Bool
    let level: DeviceLevelMonitor

    func body(content: Content) -> some View {
        content
            .modifier(HeatWatch(session: session, viewModel: viewModel))
            .modifier(SpokenProblems(session: session, viewModel: viewModel, cameraIsBlind: cameraIsBlind))
            .modifier(SpokenFraming(session: session, viewModel: viewModel, isOn: saysFraming, level: level))
    }
}

/// Says aloud what the golfer would otherwise only find out at the phone: the camera has stopped,
/// or a swing was not saved (25 Dec 2026)
private struct SpokenProblems: ViewModifier {
    let session: PracticeSessionController
    let viewModel: CaptureViewModel?
    let cameraIsBlind: Bool

    func body(content: Content) -> some View {
        content
            .onChange(of: cameraIsBlind) { _, isBlind in session.cameraStopped(isBlind) }
            .onChange(of: viewModel?.swingsNotSaved ?? 0) { old, new in
                if new > old { session.swingNotSaved() }
            }
    }
}

/// Before a session, says the framing answer aloud once the golfer has settled where they will
/// swing (`FramingTeller`): the chips can't be read from the mat
private struct SpokenFraming: ViewModifier {
    let session: PracticeSessionController
    let viewModel: CaptureViewModel?
    let isOn: Bool
    let level: DeviceLevelMonitor

    func body(content: Content) -> some View {
        content.task(id: isOn) {
            guard isOn else { return }
            var teller = FramingTeller()
            #if DEBUG
                var look = 0
            #endif
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(FramingTeller.interval))
                if Task.isCancelled { return }
                var check = FramingCheck.judge(pose: viewModel?.currentPoseKeypoints, faceOn: viewModel?.selectedCameraAngle == .faceOn)
                // A phone still in the hand, being aimed, sees whoever is in front of it
                if !level.isLevel { check = .noGolfer }
                #if DEBUG
                    if let faked = Self.faked(look: look) { check = faked }
                    look += 1
                #endif
                guard let answer = teller.look(check), let line = answer.spoken else { continue }
                FilmLog.note("framing: " + line)
                session.voice.say(line)
            }
        }
    }

    #if DEBUG
        /// Development only (`--fake-framing tooClose,noGolfer,good`): each answer in turn for five
        /// seconds, for the simulator, which sees no body
        private static func faked(look: Int) -> FramingCheck? {
            let arguments = ProcessInfo.processInfo.arguments
            guard let flag = arguments.firstIndex(of: "--fake-framing"), flag + 1 < arguments.count else { return nil }
            let answers = arguments[flag + 1].split(separator: ",").compactMap { FramingCheck(rawValue: String($0)) }
            let index = Int(Double(look) * FramingTeller.interval / 5)
            return answers.isEmpty ? nil : answers[min(index, answers.count - 1)]
        }
    #endif
}

private struct HandsFreeButtons: ViewModifier {
    let isEnabled: Bool
    /// An AirPods click
    let click: () -> Void
    /// Volume down
    let first: () -> Void
    /// Volume up
    let second: () -> Void

    /// A click and volume down arrive as the same event. The system asks the app to play a click's
    /// sound itself only when its own is switched off, and only for a click (`shouldPlaySound`), so
    /// that is what tells the two apart.
    func body(content: Content) -> some View {
        content.onCameraCaptureEvent(isEnabled: isEnabled, defaultSoundDisabled: true, primaryAction: primary, secondaryAction: secondary)
    }

    /// A press counts when the button comes up
    private func primary(_ event: AVCaptureEvent) {
        guard event.phase == .ended else { return }
        let isClick = event.shouldPlaySound
        FilmLog.note("button: \(isClick ? "AirPods click" : "volume down")")
        if isClick {
            // The click's sound, which the system leaves to the app here
            event.play(.cameraShutter)
            click()
        } else {
            first()
        }
    }

    private func secondary(_ event: AVCaptureEvent) {
        guard event.phase == .ended else { return }
        FilmLog.note("button: volume up")
        second()
    }
}

// MARK: - TVToggle

/// The practice screen on a connected TV, or a plain copy of the phone. Remembered.
private struct TVToggle: View {
    @Bindable private var tv = TVDisplayModel.shared

    var body: some View {
        Toggle(isOn: $tv.showOnTV) {
            Label("Practice Screen on the TV", symbol: .tv)
                .font(Design.TextStyle.body)
                .foregroundStyle(Design.Palette.text)
        }
        .tint(Design.Palette.accent)
        .frame(minHeight: Design.Space.target)
        .accessibilityIdentifier("tv.showOnTV")
    }
}

// MARK: - TVBridge

/// Keeps a connected TV's screen fed from the filming screen: the session's state, its newest
/// swing, the running camera, and the plane line found live at address. A view of its own so the
/// camera screen's body stays small enough to compile.
private struct TVBridge: View {
    let session: PracticeSessionController
    let viewModel: CaptureViewModel?
    let cameraRunning: Bool
    let cameraHint: String

    var body: some View {
        let tv = TVDisplayModel.shared
        Color.clear
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            // The TV's practice screen, offered while this screen is up (iOS 27 and later)
            .tvAccessory(
                isEnabled: Binding(get: { tv.showOnTV }, set: { tv.showOnTV = $0 }),
                onAvailabilityChange: { tv.availabilityChanged($0) }
            ) { TVScreen() }
            .onAppear { TVTrace.note("tv.registered") }
            .onDisappear { TVTrace.note("tv.released") }
            .onChange(of: session.state, initial: true) { _, _ in syncTV() }
            .onChange(of: session.savedSwings.last?.id) { _, _ in syncTV() }
            .onChange(of: session.replayAgainCount) { _, _ in syncTV() }
            .onChange(of: session.awaitingCall?.id) { _, _ in syncTV() }
            .onChange(of: session.savedSwings.last?.feelCall) { _, _ in syncTV() }
            .onChange(of: session.savedSwings.last?.isFavorite) { _, _ in syncTV() }
            .onChange(of: TVDisplayModel.shared.isShowing) { _, _ in syncTV() }
            .onChange(of: cameraRunning) { _, _ in syncTV() }
            .onChange(of: cameraHint) { _, _ in syncTV() }
            .onChange(of: viewModel?.selectedCameraAngle) { _, _ in syncTV() }
            .onChange(of: viewModel?.liveClubReading?.frameIndex) { _, _ in feedPlaneLine() }
    }

    /// What a connected TV shows: the session's state and its newest swing.
    private func syncTV() {
        let tv = TVDisplayModel.shared
        switch session.state {
        case .idle: tv.stage = .waiting
        case .ready: tv.stage = .ready
        case .recording: tv.stage = .recording
        }
        // After End session the last swing stays up; a new session starts clean
        if session.isActive || !session.savedSwings.isEmpty {
            tv.swing = session.savedSwings.last
            tv.swingNumber = session.savedSwings.count
        }
        tv.isAskingCall = session.awaitingCall != nil
        tv.lastCall = session.savedSwings.last?.feelCall.flatMap(PracticeSessionController.FeelCall.init(rawValue:))?.said
        tv.replayAgainCount = session.replayAgainCount
        tv.isLastSwingKept = session.savedSwings.last?.isFavorite ?? false
        // The switch can only be changed between sessions, so reading it here is enough
        tv.showsHandsFreeHint = PracticeSessionController.HandsFree.isOn && session.isActive
        tv.captureSession = cameraRunning ? viewModel?.captureSession : nil
        tv.cameraHint = cameraHint
        // The live club head is found only for a TV's plane line, only from behind (the line means
        // nothing face on), and never while a swing is being recorded at 240 fps
        let wantsLine = tv.isShowing && cameraRunning && session.state != .recording
            && viewModel?.selectedCameraAngle != .faceOn
        if viewModel?.showClubOverlay != wantsLine { viewModel?.showClubOverlay = wantsLine }
        if viewModel?.selectedCameraAngle == .faceOn { tv.planeLine.clear() }
    }

    /// One live reading of the club head and the body, for the plane line a TV shows. A frame
    /// with no head is passed on too: it ends the head's time at rest, so a head that goes and
    /// comes back has to rest again before the line is taken.
    private func feedPlaneLine() {
        guard let viewModel, let reading = viewModel.liveClubReading else { return }
        TVDisplayModel.shared.planeLine.update(
            club: reading, body: viewModel.currentPoseKeypoints, isLeftHanded: UserPreferences.shared.handedness == .left
        )
    }
}

#if DEBUG
    // MARK: - DebugFakeSwingButton

    /// Development only (`--tv-fake-swing`), for the on-device TV test: during a session, hands a
    /// saved swing to the session as if it had just been recorded, by the same path as a real one
    /// (`CaptureViewModel.lastProcessedSwing`), so the phone's replay, the voice and the TV all
    /// react as they would. Each tap takes the next older swing in the library, so the TV changes
    /// each time. It never changes or deletes a swing.
    private struct DebugFakeSwingButton: View {
        let session: PracticeSessionController
        let viewModel: CaptureViewModel?
        @Environment(\.modelContext) private var modelContext
        @State private var taps = 0

        var body: some View {
            if session.isActive, ProcessInfo.processInfo.arguments.contains("--tv-fake-swing") {
                GlassTextButton(title: "Fake swing", action: handOver)
                    .accessibilityIdentifier("debug.fakeSwing")
                    .padding(.top, 140)
                    .padding(.trailing, Design.Space.margin)
            }
        }

        private func handOver() {
            var newest = FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt, order: .reverse)])
            newest.fetchLimit = taps + 1
            guard let swings = try? modelContext.fetch(newest), let swing = swings.last else {
                TVTrace.note("fake.swing", "library empty")
                return
            }
            taps += 1
            TVTrace.note("fake.swing", "\(swing.id)")
            viewModel?.lastProcessedSwing = swing
        }
    }
#endif

// MARK: - SetupChecks

/// The set-up, checked, as chips on the picture: the phone's tilt from its motion sensor and the
/// framing from the body the camera sees. Reads the two fast-changing things itself so only this
/// view redraws with them.
private struct SetupChecks: View {
    let level: DeviceLevelMonitor
    let viewModel: CaptureViewModel?
    let conditions: FilmingConditions

    var body: some View {
        let framing = FramingCheck.judge(pose: viewModel?.currentPoseKeypoints, faceOn: viewModel?.selectedCameraAngle == .faceOn)
        VStack(spacing: Design.Space.tight) {
            if level.isAvailable || level.isLevel {
                check(level.isLevel, level.isLevel ? "Phone is level" : levelHint)
            } else {
                note("Checking level", .level)
            }
            // Nobody in the picture yet is not a fault: it says what to do, without a warning
            if framing == .noGolfer {
                note(framing.text, .golfer)
            } else {
                check(framing.isOK, framing.text)
            }
            // Heat has slowed the camera: the rate it films at now
            if let rate = PracticeText.rateChip(viewModel?.filmingFrameRate ?? PracticeText.fullFrameRate) {
                check(false, rate)
            }
            // Storage, heat and light only when something is wrong
            ForEach(conditions.warnings(isLowLight: viewModel?.autoDetectState?.isLowLight ?? false), id: \.text) { warning in
                check(false, warning.text)
            }
        }
        .padding(.horizontal, Design.Space.margin)
    }

    private func check(_ isOK: Bool, _ text: String) -> some View {
        GlassChip(text: text, symbol: isOK ? .check : .warning, tint: isOK ? Design.Palette.accent : Design.Palette.top)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel((isOK ? "OK: " : "Check: ") + text)
    }

    /// Something not judged yet
    private func note(_ text: String, _ symbol: Design.Symbol) -> some View {
        GlassChip(text: text, symbol: symbol)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(text)
    }

    private var levelHint: String {
        if abs(level.rollDegrees) > 3 {
            return level.rollDegrees > 0 ? "Tilt the top left" : "Tilt the top right"
        }
        return level.pitchDegrees > 0 ? "Tilt the top back" : "Tilt the top forward"
    }
}


/// Tells the session when the golfer stands to the ball or leaves it: nothing new is said while
/// they are at address (29 Nov 2026). Apart from the screen's body, which is long for the type-checker.
private struct AddressWatch: ViewModifier {
    let viewModel: CaptureViewModel?
    let session: PracticeSessionController

    func body(content: Content) -> some View {
        content.onChange(of: viewModel?.isInAddressPosition ?? false) { _, isInAddress in
            session.addressChanged(isInAddress: isInAddress)
        }
    }
}
