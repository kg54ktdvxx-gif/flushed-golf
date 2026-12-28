// MARK: - TVDisplay.swift

// FlushedGolf - Practice replays on a TV
//
// Indoor practice: the phone films on its tripod and a TV shows each swing in slow motion, so the
// golfer never walks back to the phone. The TV is reached by AirPlay screen mirroring (or a cable):
// no app can start mirroring itself (`AVRoutePickerView` routes media, not the screen), so the
// golfer starts it from Control Centre. While the filming screen is up, a connected TV shows
// `TVPracticeView` instead of a copy of the phone, unless the golfer turns that off.
//
// iOS 27: the app gets a connected display only through a scene accessory. In SwiftUI that is
// `.sceneAccessory { ExternalNonInteractiveAccessory(isEnabled:) { … } }` on the view the TV
// supplements, with `onAvailabilityChange` telling whether a display is there (Apple's
// "Presenting content on a connected display" and `sceneAccessory(content:)`, read 19 Nov 2026;
// Docs/Research/TV_AIRPLAY_APPLE_GUIDANCE_2026-11-19.md). Until 19 Nov the app used the UIKit
// form through a hidden view controller and a scene delegate, and never read the availability,
// so the help sheet always said no TV was connected.
//
// iOS 26 has no scene accessory, so there a TV can only copy the phone: `TVSupport` says which, and
// the help sheet, its row in Settings and the welcome tour's words follow it (28 Dec 2026).

import AVFoundation
import FlushedGolfCore
import os
import SwiftData
import SwiftUI
import UIKit

// MARK: - TVSupport

/// Whether this iPhone can give a TV its own screen. Before iOS 27 a mirrored TV is a copy of the phone.
enum TVSupport {
    nonisolated static var hasOwnScreen: Bool {
        if #available(iOS 27.0, *) { true } else { false }
    }
}

extension View {
    /// Offers `screen` to a connected TV and passes on whether one is there. Before iOS 27 it does
    /// nothing, so the TV stays a copy of the phone.
    @ViewBuilder
    func tvAccessory(
        isEnabled: Binding<Bool>,
        onAvailabilityChange: @escaping @MainActor (Bool) -> Void,
        @ViewBuilder screen: @escaping () -> some View
    ) -> some View {
        if #available(iOS 27.0, *) {
            sceneAccessory {
                ExternalNonInteractiveAccessory(isEnabled: isEnabled) { screen() }
                    .onAvailabilityChange { onAvailabilityChange($0) }
            }
        } else {
            self
        }
    }
}

// MARK: - TVDisplayModel

/// What the TV shows. The filming screen writes it; the TV's window reads it.
@MainActor
@Observable
final class TVDisplayModel {
    static let shared = TVDisplayModel()

    init() {}

    enum Stage: Equatable {
        /// The filming screen is up but no session is running.
        case waiting
        /// A session is running and waiting for a swing.
        case ready
        /// A swing is being recorded.
        case recording
    }

    var stage: Stage = .waiting {
        didSet { if stage != oldValue { TVTrace.note("stage", "\(stage)") } }
    }
    /// The newest swing of the session; it loops on the TV until the next one is saved.
    var swing: RecordedSwing? {
        didSet { if swing?.id != oldValue?.id { TVTrace.note("tv.swing", swing.map { "\($0.id)" } ?? "none") } }
    }
    /// Its number in the session, from 1.
    var swingNumber = 0
    /// "Call it first": the replay is held while the golfer says how the swing felt
    var isAskingCall = false
    /// What the golfer said of the last swing ("You said: good"); nil when they did not say
    var lastCall: String?
    /// Goes up when the golfer asks for the last swing again: the replay starts over
    var replayAgainCount = 0
    /// The last swing is starred ("kept" with the hands-free buttons)
    var isLastSwingKept = false
    /// Say what the hands-free buttons do, while they act
    var showsHandsFreeHint = false
    /// A TV is connected (mirrored or by cable) and could show the practice screen: the system's
    /// own answer (`onAvailabilityChange`), from whichever accessory is up, the filming screen's or
    /// the help sheet's.
    private(set) var isAvailable = false
    /// The practice screen is on the TV now.
    private(set) var isShowing = false
    /// Show the practice screen on a connected TV while filming. Off: the TV stays a copy of the
    /// phone. On unless the golfer turns it off on the filming screen.
    var showOnTV = UserDefaults.standard.object(forKey: "tvShowPractice") as? Bool ?? true {
        didSet { UserDefaults.standard.set(showOnTV, forKey: "tvShowPractice") }
    }
    /// The camera the phone is running, for the TV's live picture. Nil when the camera is off.
    var captureSession: AVCaptureSession? {
        didSet { if (captureSession == nil) != (oldValue == nil) { TVTrace.note("tv.live", captureSession == nil ? "off" : "on") } }
    }
    /// Why there is no live picture yet, for the TV's LIVE pane: the TV shows the practice screen only
    /// while the filming screen is open, so this is the camera starting, access being off, or the
    /// camera failing. Until 19 Nov the pane said "Open the camera on your iPhone" with it open.
    var cameraHint = "Starting the camera"
    /// The golfer's plane line, taken live each time they settle at address.
    var planeLine = LivePlaneLine() {
        didSet { if (planeLine.held == nil) != (oldValue.held == nil) { TVTrace.note("tv.planeLine", planeLine.held == nil ? "cleared" : "set") } }
    }
    /// Flip the live picture left to right, like a mirror. The replay is never flipped.
    var mirrorLive = UserDefaults.standard.bool(forKey: "tvMirrorLive") {
        didSet { UserDefaults.standard.set(mirrorLive, forKey: "tvMirrorLive") }
    }

    func availabilityChanged(_ available: Bool) {
        guard available != isAvailable else { return }
        isAvailable = available
        TVTrace.note("tv.available", available ? "yes" : "no")
    }

    func showingChanged(_ showing: Bool) {
        isShowing = showing
    }

    /// Back to nothing, when the filming screen closes.
    func reset() {
        stage = .waiting
        swing = nil
        swingNumber = 0
        captureSession = nil
        planeLine.clear()
    }
}

// MARK: - TVScreen

/// What a connected TV shows while the filming screen is up: the practice screen, full screen on
/// black. The filming screen's `TVBridge` offers it as a scene accessory; the system shows it when a
/// TV is there and the golfer leaves "Practice screen on the TV" on. It takes no touches.
struct TVScreen: View {
    var body: some View {
        TVPracticeView(model: .shared)
            .background(Color.black)
            .ignoresSafeArea()
        #if DEBUG
            .background(TVScreenProbe())
        #endif
            .onAppear {
                TVDisplayModel.shared.showingChanged(true)
                TVTrace.note("tv.connected")
            }
            .onDisappear {
                TVDisplayModel.shared.showingChanged(false)
                TVTrace.note("tv.disconnected")
            }
    }
}

#if DEBUG
    // MARK: - TVScreenProbe

    /// Development only (`--tv-trace`): from inside the TV's own window, notes the TV's size and
    /// frame rate and runs `TVFrameMonitor` on its display.
    private struct TVScreenProbe: UIViewRepresentable {
        func makeUIView(context: Context) -> Probe { Probe() }
        func updateUIView(_ view: Probe, context: Context) {}

        final class Probe: UIView {
            private var monitor: TVFrameMonitor?

            override func didMoveToWindow() {
                super.didMoveToWindow()
                monitor?.stop()
                monitor = nil
                guard TVTrace.isOn, let scene = window?.windowScene else { return }
                let size = scene.screen.bounds.size
                TVTrace.note("tv.screen", "\(Int(size.width))x\(Int(size.height)) scale=\(scene.screen.scale) maxfps=\(scene.screen.maximumFramesPerSecond)")
                monitor = TVFrameMonitor(scene: scene)
            }
        }
    }
#endif

// MARK: - TVPracticeView

/// The TV's whole screen, read from across the room: the live picture with the golfer's own plane
/// line, the newest swing looping in slow motion with its club path, and the swing's numbers.
/// Two upright pictures and a panel fill a 16:9 screen exactly. Sizes follow the screen's height.
struct TVPracticeView: View {
    let model: TVDisplayModel

    /// Replay speed on the TV. Slower than the phone's ½×: the TV is for studying the swing.
    static let replayRate: Float = 0.25
    /// The camera films upright: 9 wide to 16 high.
    static let pictureAspect: CGFloat = 9.0 / 16.0

    var body: some View {
        GeometryReader { geometry in
            let unit = geometry.size.height / 100
            let paneWidth = geometry.size.height * Self.pictureAspect
            HStack(spacing: 0) {
                pane(title: "LIVE", unit: unit) {
                    if let session = model.captureSession {
                        TVLivePane(session: session, line: model.planeLine.held)
                            .scaleEffect(x: model.mirrorLive ? -1 : 1, y: 1)
                    } else {
                        hint(model.cameraHint, unit: unit)
                    }
                }
                .frame(width: paneWidth)

                pane(title: model.swing == nil ? "LAST SWING" : "SWING \(model.swingNumber) · ¼×", unit: unit) {
                    if model.isAskingCall {
                        // Feel first: the swing is not shown until the golfer has said, or the time is up
                        VStack(spacing: unit * 3) {
                            hint(PracticeSessionController.CallItFirst.question, unit: unit)
                            // Only while the buttons act
                            if model.showsHandsFreeHint {
                                Text(PracticeSessionController.CallItFirst.hint)
                                    .font(.system(size: unit * 2.6, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.6))
                                    .multilineTextAlignment(.center)
                            }
                        }
                    } else if let swing = model.swing {
                        TVSwingReplay(swing: swing, rate: Self.replayRate, again: model.replayAgainCount)
                            .id(swing.id)
                    } else {
                        hint(model.stage == .waiting
                            ? "Start a session on your iPhone. Each swing replays here."
                            : "Your swing will replay here in slow motion.", unit: unit)
                    }
                }
                .frame(width: paneWidth)

                panel(unit: unit)
                    .frame(maxWidth: .infinity)
            }
        }
        .background(Color.black)
        .ignoresSafeArea()
        .environment(\.colorScheme, .dark)
    }

    // MARK: Parts

    private func pane(title: String, unit: CGFloat, @ViewBuilder content: () -> some View) -> some View {
        ZStack(alignment: .topLeading) {
            Color.black
            content()
            Text(title)
                .font(.system(size: unit * 2.6, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, unit * 1.6)
                .padding(.vertical, unit * 0.8)
                .background(Color.black.opacity(0.6), in: Capsule())
                .padding(unit * 2)
        }
        .clipped()
    }

    private func hint(_ text: String, unit: CGFloat) -> some View {
        Text(text)
            .font(.system(size: unit * 3.4, weight: .medium))
            .foregroundStyle(.white.opacity(0.7))
            .multilineTextAlignment(.center)
            .padding(unit * 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func panel(unit: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: unit * 4) {
            VStack(alignment: .leading, spacing: unit) {
                Text("TEMPO")
                    .font(.system(size: unit * 3, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text(model.swing.map(Self.tempoText) ?? "—")
                    .font(.system(size: unit * 10, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.white)
                    .minimumScaleFactor(0.5)
                    .lineLimit(1)
            }

            VStack(alignment: .leading, spacing: unit) {
                Text("PLANE LINE")
                    .font(.system(size: unit * 3, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
                Text(model.planeLine.held == nil ? "Stand still at address to set it" : "Set from your address")
                    .font(.system(size: unit * 3.4, weight: .medium))
                    .foregroundStyle(.white)
            }

            if model.swing != nil, !model.isAskingCall, let call = model.lastCall {
                Text(call.uppercased())
                    .font(.system(size: unit * 3, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.6))
            }
            if model.swing != nil, model.isLastSwingKept {
                Text("KEPT")
                    .font(.system(size: unit * 3, weight: .semibold))
                    .foregroundStyle(AppColors.Studio.gold)
            }

            Spacer(minLength: 0)

            // Not during the question, when the same buttons answer it
            if model.showsHandsFreeHint, !model.isAskingCall, model.swing != nil {
                Text(PracticeSessionController.HandsFree.hint)
                    .font(.system(size: unit * 2.6, weight: .medium))
                    .foregroundStyle(.white.opacity(0.6))
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
            }

            HStack(spacing: unit * 1.5) {
                Circle()
                    .fill(model.stage == .recording ? Color.red : AppColors.Studio.accent)
                    .frame(width: unit * 2.4, height: unit * 2.4)
                Text(Self.stageText(model.stage))
                    .font(.system(size: unit * 3.6, weight: .semibold))
                    .foregroundStyle(.white)
            }
        }
        .padding(.vertical, unit * 8)
        .padding(.horizontal, unit * 4)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.white.opacity(0.06))
    }

    // MARK: Text

    static func stageText(_ stage: TVDisplayModel.Stage) -> String {
        switch stage {
        case .waiting: "No session running"
        case .ready: "Ready for your swing"
        case .recording: "Recording"
        }
    }

    static func tempoText(for swing: RecordedSwing) -> String {
        if swing.isProcessing { return "…" }
        if let ratio = swing.decodedMetrics?.tempoRatio, ratio.isFinite, ratio > 0 {
            return SwingText.tempo(Double(ratio))
        }
        return "—"
    }
}

// MARK: - TVLivePane

/// The camera's live picture, whole (never cropped), with the plane line held from address.
private struct TVLivePane: View {
    let session: AVCaptureSession
    let line: LivePlaneLine.Line?

    var body: some View {
        GeometryReader { geometry in
            let size = CGSize(width: 1080, height: 1920)
            let rect = OverlayLayoutHelper.calculateVideoRect(containerSize: geometry.size, videoSize: size)
            ZStack {
                TVCameraLayer(session: session)
                AddressShaftLineView(
                    address: line?.head,
                    hands: line?.hands,
                    shoulder: line?.shoulder,
                    videoSize: size,
                    videoRect: rect,
                    isVisible: true,
                    labelOpacity: 1,
                    labelScale: 2
                )
            }
        }
    }
}

/// A second preview of the capture session the phone is already running.
private struct TVCameraLayer: UIViewRepresentable {
    let session: AVCaptureSession

    func makeUIView(context: Context) -> CameraPreview.PreviewView {
        let view = CameraPreview.PreviewView()
        view.previewLayer.session = session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ view: CameraPreview.PreviewView, context: Context) {
        if view.previewLayer.session !== session {
            view.previewLayer.session = session
        }
    }

    static func dismantleUIView(_ view: CameraPreview.PreviewView, coordinator: ()) {
        view.previewLayer.session = nil
    }
}

// MARK: - TVSwingReplay

/// The newest swing, looping in slow motion with what the swing player draws: the club path and
/// the plane line from that swing's own address. It uses the player's view model, so the path is
/// the same one the player shows, and it fills in by itself when the analysis finishes. Played
/// on the phone and drawn on the TV, so nothing depends on what the TV can decode.
private struct TVSwingReplay: View {
    let swing: RecordedSwing
    let rate: Float
    /// Changes when the golfer asks to see the swing again: back to its start
    var again = 0

    @State private var viewModel: VideoPlayerViewModel?
    @AppStorage("clubPathColorBySpeed") private var clubPathBySpeed = true
    /// For the trace: the replay's picture has moved since it became ready
    @State private var sawPlayback = false

    var body: some View {
        GeometryReader { geometry in
            if let viewModel {
                let size = viewModel.videoSize.width > 0 ? viewModel.videoSize : CGSize(width: 1080, height: 1920)
                let rect = OverlayLayoutHelper.calculateVideoRect(containerSize: geometry.size, videoSize: size)
                ZStack {
                    VideoPlayerView(player: viewModel.player)
                    ClubTrailOverlayView(
                        fullSmoothedTrail: viewModel.fullSmoothedTrail,
                        currentFrame: viewModel.currentFrameNumber,
                        currentTime: viewModel.currentTime.seconds,
                        isPlaying: viewModel.isPlaying,
                        videoSize: viewModel.videoSize,
                        videoRect: rect,
                        isVisible: true,
                        fadeAfter: viewModel.clubSwing?.impact.time,
                        colorBySpeed: clubPathBySpeed
                    )
                    AddressShaftLineView(
                        address: viewModel.clubSwing?.address,
                        hands: viewModel.clubSwing?.addressHands,
                        shoulder: viewModel.addressTrailShoulder,
                        videoSize: viewModel.overlayVideoSize,
                        videoRect: rect,
                        isVisible: true,
                        labelOpacity: 1,
                        labelScale: 2
                    )
                }
            }
        }
        .onAppear(perform: start)
        .onDisappear { viewModel?.pause() }
        .onChange(of: again) { _, _ in
            guard let viewModel else { return }
            Task {
                await viewModel.seek(to: .zero)
                viewModel.play()
                viewModel.setPlaybackRate(rate)
            }
            TVTrace.note("replay.again", "\(swing.id)")
        }
        .onChange(of: swing.isProcessing) { _, processing in
            // The path and the line arrive with the analysis, about ten seconds after the swing
            if !processing {
                viewModel?.reloadAnalysisData()
                TVTrace.note("replay.analysis", "\(swing.id)")
            }
        }
        .onChange(of: viewModel?.isReadyToPlay ?? false) { _, ready in
            if ready { TVTrace.note("replay.ready", "\(swing.id)") }
        }
        .onChange(of: viewModel?.currentTime.seconds ?? 0) { old, new in
            guard !sawPlayback, viewModel?.isReadyToPlay == true, new != old else { return }
            sawPlayback = true
            TVTrace.note("replay.playing", "\(swing.id) rate=\(viewModel?.player.rate ?? 0)")
        }
    }

    private func start() {
        let model = ViewModelStore.shared.getOrCreateViewModel(for: swing)
        model.restorePlaybackIfNeeded()
        model.isLooping = true
        model.player.isMuted = true
        model.play()
        model.setPlaybackRate(rate)
        viewModel = model
        TVTrace.note("replay.start", "\(swing.id) ready=\(model.isReadyToPlay)")
    }
}

// MARK: - TVHelpSheet

/// How to get the replays onto a TV, and whether one is connected now.
struct TVHelpSheet: View {
    let model: TVDisplayModel
    @Environment(\.dismiss) private var dismiss

    /// No app can start screen mirroring, so the steps are the system's own. Screen Mirroring can be
    /// taken out of Control Centre (it was on the owner's phone, 19 Nov 2026), so step 2 says how to
    /// put it back.
    private static let steps = [
        "Swipe down from the top-right corner of the iPhone to open Control Centre.",
        "Tap Screen Mirroring and choose your Apple TV or AirPlay TV. Not there? Tap + at the top left, then Add a Control, and add Screen Mirroring.",
        "Back in Flushed Golf, tap Film. The TV switches to your practice screen."
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                HStack(alignment: .top, spacing: Design.Space.gap) {
                    Image(symbol: model.isAvailable ? .check : .tv)
                        .font(.title3)
                        .foregroundStyle(model.isAvailable ? Design.Palette.accent : Design.Palette.secondText)
                        .accessibilityHidden(true)
                    Text(model.isAvailable
                        ? "TV connected. Tap Film and it shows you live, and each swing in slow motion."
                        : "No TV connected yet.")
                        .font(Design.TextStyle.body)
                        .foregroundStyle(Design.Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("tv.status")
                }
                .designCard()

                VStack(alignment: .leading, spacing: 6) {
                    DesignGroup {
                        Toggle(isOn: Binding(get: { model.mirrorLive }, set: { model.mirrorLive = $0 })) {
                            Text("Mirror the Live Picture")
                                .font(Design.TextStyle.body)
                                .foregroundStyle(Design.Palette.text)
                        }
                        .tint(Design.Palette.accent)
                        .frame(minHeight: 52)
                    }
                    Text("Flips the live picture left to right. The replay always plays as filmed.")
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }

                VStack(alignment: .leading, spacing: 6) {
                    Text("To Connect")
                        .font(Design.TextStyle.note.weight(.semibold))
                        .foregroundStyle(Design.Palette.secondText)
                        .padding(.horizontal, 4)
                        .accessibilityAddTraits(.isHeader)
                    VStack(alignment: .leading, spacing: Design.Space.gap) {
                        ForEach(Array(Self.steps.enumerated()), id: \.offset) { index, step in
                            HStack(alignment: .firstTextBaseline, spacing: Design.Space.gap) {
                                Text("\(index + 1)")
                                    .font(Design.TextStyle.headline)
                                    .monospacedDigit()
                                    .foregroundStyle(Design.Palette.accent)
                                    .frame(minWidth: 18)
                                    .accessibilityHidden(true)
                                Text(step)
                                    .font(Design.TextStyle.body)
                                    .foregroundStyle(Design.Palette.text)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .combine)
                            .accessibilityLabel("Step \(index + 1). \(step)")
                        }
                    }
                    .designCard()
                    Text("A USB-C to HDMI cable works too. The TV shows you live with your plane line, and each swing in slow motion with its club path. To keep a plain copy of the phone instead, turn off Practice Screen on the TV on the filming screen.")
                        .font(Design.TextStyle.note)
                        .foregroundStyle(Design.Palette.secondText)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 4)
                }
            }
            .padding(.horizontal, Design.Space.margin)
            .padding(.top, Design.Space.tight)
            .padding(.bottom, 24)
        }
        // Only to ask the system whether a TV is there: never enabled, so the TV keeps showing
        // a copy of the phone while this sheet is up
        .tvAccessory(isEnabled: .constant(false), onAvailabilityChange: { model.availabilityChanged($0) }) { EmptyView() }
        .designSheet(title: "Replays on a TV") { dismiss() }
        .presentationDetents([.medium, .large])
    }
}

// MARK: - TVTrace

/// Development only (`--tv-trace`): each TV event, with the time, in `Library/Caches/tv_trace.log`
/// in the app's container, for the on-device TV test (`FlushedGolfApp/Scripts/tv_device_test.sh`
/// fetches it). Times are the wall clock in seconds, so they line up with the Mac's screenshots of
/// the Apple TV. The first event of a launch starts a new file. Nothing happens in a release build.
enum TVTrace {
    #if DEBUG
        static let isOn = ProcessInfo.processInfo.arguments.contains("--tv-trace")
        static let fileURL = URL.cachesDirectory.appending(path: "tv_trace.log")
        private static let queue = DispatchQueue(label: "com.flushedgolf.tv-trace")
        /// Removes the last launch's file, once, before the first line is written
        private static let freshFile: Bool = {
            try? FileManager.default.removeItem(at: fileURL)
            return true
        }()
    #endif

    static func note(_ event: String, _ detail: String = "") {
        #if DEBUG
            guard isOn else { return }
            let line = String(format: "%.3f", Date().timeIntervalSince1970) + "\t\(event)\t\(detail)\n"
            queue.async {
                _ = freshFile
                guard let data = line.data(using: .utf8) else { return }
                if let handle = try? FileHandle(forWritingTo: fileURL) {
                    defer { try? handle.close() }
                    _ = try? handle.seekToEnd()
                    try? handle.write(contentsOf: data)
                } else {
                    try? data.write(to: fileURL)
                }
            }
        #endif
    }
}

#if DEBUG
    // MARK: - TVFrameMonitor

    /// Development only (`--tv-trace`): how evenly the app draws on the TV. Every 5 s it writes the
    /// frame rate of the TV's screen, the number of hitches (a frame more than 1.5 frame times after
    /// the last) and the longest gap. It sees the app's side only: what AirPlay does after that, the
    /// phone can't measure.
    @MainActor
    final class TVFrameMonitor: NSObject {
        private var link: CADisplayLink?
        private var last: CFTimeInterval = 0
        private var periodStart: CFTimeInterval = 0
        private var frames = 0
        private var hitches = 0
        private var longest: CFTimeInterval = 0

        init(scene: UIWindowScene) {
            super.init()
            // A scene of its own on the TV exists only from iOS 27 (`TVSupport`)
            guard #available(iOS 27.0, *) else { return }
            link = scene.displayLink(target: self, selector: #selector(tick(_:)))
            link?.add(to: .main, forMode: .common)
        }

        func stop() {
            link?.invalidate()
            link = nil
        }

        @objc private func tick(_ link: CADisplayLink) {
            let now = link.timestamp
            let frameTime = link.duration > 0 ? link.duration : 1.0 / 60
            if last > 0 {
                let gap = now - last
                if gap > frameTime * 1.5 { hitches += 1 }
                longest = max(longest, gap)
            } else {
                periodStart = now
            }
            last = now
            frames += 1
            if now - periodStart >= 5 {
                let fps = Double(frames) / (now - periodStart)
                TVTrace.note("tv.frames", String(format: "fps=%.1f hitches=%d longest=%.0fms", fps, hitches, longest * 1000))
                periodStart = now
                frames = 0
                hitches = 0
                longest = 0
            }
        }
    }
#endif

// MARK: - TVPreviewDebugView

#if DEBUG
    /// Development only (`--tv-preview`): the TV's screen drawn small on the phone with the newest
    /// swing, to check its layout without a TV.
    struct TVPreviewDebugView: View {
        @Environment(\.modelContext) private var modelContext
        @State private var model = TVDisplayModel()

        var body: some View {
            GeometryReader { geometry in
                let scale = geometry.size.width / 1920
                TVPracticeView(model: model)
                    .frame(width: 1920, height: 1080)
                    .scaleEffect(scale, anchor: .topLeading)
                    .frame(width: geometry.size.width, height: 1080 * scale, alignment: .topLeading)
                    .frame(maxHeight: .infinity)
            }
            .background(Color(white: 0.2))
            .onAppear {
                var newest = FetchDescriptor<RecordedSwing>(sortBy: [SortDescriptor(\.recordedAt, order: .reverse)])
                newest.fetchLimit = 1
                model.swing = try? modelContext.fetch(newest).first
                model.swingNumber = model.swing == nil ? 0 : 3
                model.stage = .ready
            }
        }
    }
#endif
