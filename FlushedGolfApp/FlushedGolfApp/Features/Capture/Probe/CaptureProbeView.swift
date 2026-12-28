// MARK: - CaptureProbeView.swift

// FlushedGolf - Capture probe (Phase 0 of Docs/TRACKING_RD_PLAN.md)
//
// Developer screen: pick a format and shutter, watch the exposure the camera actually uses,
// record probe clips with a settings sidecar, and share the format report.
//
// The range sequence at the top runs the fixed clip list hands-free: one tap, then the phone
// speaks each step, counts down, records 10 s and moves on. See CaptureProbeRangeSequence.swift.

// A developer tool, opened only from Settings › Developer in debug builds: left out of release builds.
#if DEBUG
import AVFoundation
import SwiftUI

// MARK: - CaptureProbeViewModel

@available(iOS 27.0, *)
@MainActor
@Observable
final class CaptureProbeViewModel {
    let session = CaptureProbeSession()

    var formats: [CaptureProbeFormat] = []
    var settings = CaptureProbeSettings()
    var live = CaptureProbeLiveState()
    var isConfigured = false
    var isRecording = false
    var clips: [URL] = []
    var errorMessage: String?
    var formatReport = ""

    // Range sequence
    let steps = CaptureProbeRangeStep.sequence()
    var stepIndex = 0
    var runState: CaptureProbeRunState = .idle
    var isRunning: Bool { runTask != nil }

    /// Seconds the golfer gets to walk back and take address.
    static let countdownSeconds = 15
    /// Longer when the club changes: back to the bag, swap, walk back.
    static let countdownAfterClubChangeSeconds = 25
    static let clipSeconds: TimeInterval = 10

    private var readoutTask: Task<Void, Never>?
    private var applyTask: Task<Void, Never>?
    private var runTask: Task<Void, Never>?
    private let voice = CaptureProbeVoice()

    var selectedFormat: CaptureProbeFormat? {
        formats.first { $0.id == settings.formatID }
    }

    var currentStep: CaptureProbeRangeStep { steps[min(stepIndex, steps.count - 1)] }

    func start() async {
        formats = await session.enumerateFormats()
        formatReport = session.formatReport()
        clips = CaptureProbeSession.recordedClips()
        applyStepSettings()
        if settings.formatID == nil {
            // No format matches the sequence (not an iPhone 17 Pro Max): prefer the fastest format that accepts a fixed shutter
            settings.formatID = (formats.first { $0.supportsAnyFixedShutter } ?? formats.first)?.id
        }
        await apply()
        // A clip takes ~30 s from tap to the walk back; the default auto-lock is 30 s
        UIApplication.shared.isIdleTimerDisabled = true
        voice.activate()
        readoutTask?.cancel()
        readoutTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .milliseconds(250))
                guard let self, let sample = self.session.readExposure() else { continue }
                self.live.exposureDuration = sample.exposureDuration
                self.live.iso = sample.iso
                self.live.lensAperture = sample.lensAperture
                self.live.thermalState = CaptureProbeSession.thermalLabel()
            }
        }
    }

    func stop() {
        pauseRun(speak: false)
        readoutTask?.cancel()
        readoutTask = nil
        UIApplication.shared.isIdleTimerDisabled = false
        voice.deactivate()
        session.stop()
        isConfigured = false
    }

    /// Re-run the session with the current settings. Serialised: a second caller waits for the
    /// configure in flight and then returns if the settings are already applied, so the picker
    /// `onChange` and the range sequence can both call it without reconfiguring twice.
    func apply() async {
        if let task = applyTask { await task.value }
        guard !isRecording else { return }
        guard !(isConfigured && settings == session.appliedSettings) else { return }
        let task = Task { @MainActor in
            do {
                live = try await session.configure(settings)
                isConfigured = true
                errorMessage = nil
            } catch {
                isConfigured = false
                errorMessage = error.localizedDescription
            }
        }
        applyTask = task
        await task.value
        applyTask = nil
    }

    /// Manual clip from the pickers: 5 s, no step label.
    func recordClip() async {
        guard isConfigured, !isRecording, !isRunning else { return }
        isRecording = true
        defer { isRecording = false }
        do {
            _ = try await session.record(duration: 5)
            clips = CaptureProbeSession.recordedClips()
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func deleteClip(_ url: URL) {
        try? FileManager.default.removeItem(at: url)
        try? FileManager.default.removeItem(at: url.deletingPathExtension().appendingPathExtension("json"))
        clips = CaptureProbeSession.recordedClips()
    }

    // MARK: Range sequence

    /// Clips on disk for this step (file name ends with the step's label, format and shutter).
    func recordedClipCount(for step: CaptureProbeRangeStep) -> Int {
        guard let format = step.matchingFormat(in: formats) else { return 0 }
        let suffix = CaptureProbeSession.clipSuffix(label: step.label, format: format, shutter: step.shutter)
        return clips.filter { $0.deletingPathExtension().lastPathComponent.hasSuffix(suffix) }.count
    }

    func selectStep(_ index: Int) {
        guard !isRunning, steps.indices.contains(index) else { return }
        stepIndex = index
        if runState == .finished || runState == .waitingForMove { runState = .idle }
        applyStepSettings()
    }

    private func applyStepSettings() {
        let step = currentStep
        if let format = step.matchingFormat(in: formats) { settings.formatID = format.id }
        settings.shutter = step.shutter
    }

    func startRun() {
        guard !isRunning, !isRecording, !formats.isEmpty, runState != .finished else { return }
        runTask = Task { @MainActor [weak self] in
            await self?.runSequence()
            self?.runTask = nil
        }
    }

    func pauseRun(speak: Bool = true) {
        guard let task = runTask else { return }
        task.cancel()
        runTask = nil
        if isRecording { session.stopRecording() }
        runState = .idle
        if speak { voice.say("Paused", interrupting: true) }
    }

    private func runSequence() async {
        var previousStep: CaptureProbeRangeStep?
        while stepIndex < steps.count, !Task.isCancelled {
            let step = currentStep
            if let previousStep, previousStep.view != step.view {
                // The phone has to move: stop and wait for a tap
                runState = .waitingForMove
                voice.say("Move the phone. \(step.view.placement) Then tap to continue.", interrupting: true)
                return
            }
            applyStepSettings()
            await apply()
            guard isConfigured, !Task.isCancelled else { runState = .idle; return }

            let clubChanged = previousStep != nil && previousStep?.club != step.club
            let delay = clubChanged ? Self.countdownAfterClubChangeSeconds : Self.countdownSeconds
            voice.say(step.spoken, interrupting: true)
            for remaining in stride(from: delay, through: 1, by: -1) {
                runState = .countdown(remaining)
                if remaining <= 3 { voice.say("\(remaining)") }
                do { try await Task.sleep(for: .seconds(1)) } catch { runState = .idle; return }
            }

            runState = .recording
            voice.say("Go", interrupting: true)
            isRecording = true
            do {
                _ = try await session.record(duration: Self.clipSeconds, label: step.label)
            } catch {
                isRecording = false
                errorMessage = error.localizedDescription
                runState = .idle
                return
            }
            isRecording = false
            clips = CaptureProbeSession.recordedClips()
            guard !Task.isCancelled else { runState = .idle; return }
            voice.say("Done")
            previousStep = step
            if stepIndex == steps.count - 1 {
                runState = .finished
                voice.say("All clips recorded.")
                return
            }
            stepIndex += 1
        }
        runState = .idle
    }
}

// MARK: - CaptureProbeView

@available(iOS 27.0, *)
struct CaptureProbeView: View {
    @State private var model = CaptureProbeViewModel()

    var body: some View {
        List {
            Section {
                CaptureProbePreview(session: model.session)
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .frame(maxHeight: 320)
                    .frame(maxWidth: .infinity)
                    .listRowInsets(EdgeInsets())
                    .overlay(alignment: .bottomLeading) { readout }
            }

            Section("Range sequence") {
                rangeStepRow
                Button {
                    model.startRun()
                } label: {
                    Label(runButtonTitle, systemImage: model.runState == .finished ? "checkmark" : "play.fill")
                        .font(.title3.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 56)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!model.isConfigured || model.isRunning || model.formats.isEmpty || model.runState == .finished)
                Text("One tap runs the clips hands-free: \(CaptureProbeViewModel.countdownSeconds) s to get to address (\(CaptureProbeViewModel.countdownAfterClubChangeSeconds) s after a club change), \(Int(CaptureProbeViewModel.clipSeconds)) s recording, then the next clip. Tap the screen to pause. Back and Next redo or skip a clip.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
            }

            Section("Format") {
                if model.formats.isEmpty {
                    Text("No back camera found. The probe needs a real iPhone.")
                        .foregroundStyle(.secondary)
                }
                Picker("Format", selection: $model.settings.formatID) {
                    ForEach(model.formats) { format in
                        Text(formatRow(format)).tag(Optional(format.id))
                    }
                }
                .pickerStyle(.navigationLink)
                if let format = model.selectedFormat {
                    LabeledContent("Exposure range", value: "\(CaptureProbeSession.fraction(format.minExposureDuration))–\(CaptureProbeSession.fraction(format.maxExposureDuration)) s")
                    LabeledContent("ISO range", value: "\(Int(format.minISO))–\(Int(format.maxISO))")
                    LabeledContent("Shutter priority", value: shutterSupportText(format))
                }
            }

            Section("Exposure") {
                Picker("Shutter", selection: $model.settings.shutter) {
                    ForEach(CaptureProbeShutter.allCases) { shutter in
                        Text(shutter.label).tag(shutter)
                    }
                }
                .pickerStyle(.segmented)
                Toggle("Subject-motion exposure signal", isOn: $model.settings.subjectMotionSignal)
                Toggle("Turn low-light noise reduction off", isOn: $model.settings.disableLowLightNoiseReduction)
                LabeledContent("Noise reduction", value: model.live.noiseReductionSupported
                    ? (model.live.noiseReductionEnabled ? "on" : "off")
                    : "not supported by this format")
                LabeledContent("Active signals", value: model.live.activeSignals.isEmpty ? "none" : model.live.activeSignals.joined(separator: ", "))
                Text(model.live.statusMessage)
                    .font(.footnote)
                    .foregroundStyle(model.live.shutterPriorityAccepted || model.settings.shutter == .auto ? Color.secondary : Color.red)
            }

            Section {
                Button {
                    Task { await model.recordClip() }
                } label: {
                    Label(model.isRecording ? "Recording…" : "Record 5-second clip with these settings", systemImage: "record.circle")
                }
                .disabled(!model.isConfigured || model.isRecording || model.isRunning)
                if let error = model.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }

            Section("Clips (Documents/CaptureProbe)") {
                if model.clips.isEmpty {
                    Text("None yet").foregroundStyle(.secondary)
                }
                ForEach(model.clips, id: \.self) { url in
                    HStack {
                        Text(url.deletingPathExtension().lastPathComponent)
                            .font(.caption.monospaced())
                            .lineLimit(2)
                        Spacer()
                        ShareLink(items: [url, url.deletingPathExtension().appendingPathExtension("json")]) {
                            Image(systemName: "square.and.arrow.up")
                        }
                    }
                    .swipeActions {
                        Button(role: .destructive) { model.deleteClip(url) } label: { Label("Delete", systemImage: "trash") }
                    }
                }
            }

            Section("Format report") {
                ShareLink(item: model.formatReport) {
                    Label("Share report for all formats", systemImage: "doc.text")
                }
                .disabled(model.formatReport.isEmpty)
                Text(model.formatReport)
                    .font(.system(size: 10, design: .monospaced))
                    .textSelection(.enabled)
            }
        }
        .navigationTitle("Capture Probe")
        .navigationBarTitleDisplayMode(.inline)
        .task { await model.start() }
        .onDisappear { model.stop() }
        .onChange(of: model.settings) { _, _ in
            Task { await model.apply() }
        }
        .overlay {
            if model.isRunning {
                CaptureProbeRunOverlay(state: model.runState, step: model.currentStep, stepCount: model.steps.count) {
                    model.pauseRun()
                }
            }
        }
    }

    private var rangeStepRow: some View {
        let step = model.currentStep
        let recorded = model.recordedClipCount(for: step)
        return HStack(spacing: 12) {
            Button {
                model.selectStep(model.stepIndex - 1)
            } label: {
                Image(systemName: "chevron.left").font(.title2).frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(model.stepIndex == 0 || model.isRunning)

            VStack(alignment: .leading, spacing: 2) {
                Text("Clip \(step.number) of \(model.steps.count)").font(.headline)
                Text("\(step.view.title) · \(step.title)")
                Text(step.view.placement).font(.footnote).foregroundStyle(.secondary)
                if recorded > 0 {
                    Label("Recorded \(recorded == 1 ? "once" : "\(recorded) times")", systemImage: "checkmark.circle.fill")
                        .font(.footnote)
                        .foregroundStyle(.green)
                }
            }
            Spacer(minLength: 0)

            Button {
                model.selectStep(model.stepIndex + 1)
            } label: {
                Image(systemName: "chevron.right").font(.title2).frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.bordered)
            .disabled(model.stepIndex >= model.steps.count - 1 || model.isRunning)
        }
    }

    private var runButtonTitle: String {
        switch model.runState {
        case .finished: "All \(model.steps.count) clips recorded"
        case .waitingForMove: "Phone moved, continue from clip \(model.currentStep.number)"
        default: "Start from clip \(model.currentStep.number)"
        }
    }

    private var readout: some View {
        VStack(alignment: .leading, spacing: 2) {
            if model.live.exposureDuration > 0 {
                Text("shutter \(CaptureProbeSession.fraction(model.live.exposureDuration)) s")
                Text("ISO \(Int(model.live.iso))  f/\(String(format: "%.1f", model.live.lensAperture))")
            } else {
                Text("no camera")
            }
            Text("thermal \(model.live.thermalState.isEmpty ? "—" : model.live.thermalState)")
        }
        .font(.caption.monospaced())
        .padding(6)
        .background(.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6))
        .foregroundStyle(.white)
        .padding(8)
    }

    private func formatRow(_ format: CaptureProbeFormat) -> String {
        "\(format.label) \(format.pixelFormat)\(format.supportsAnyFixedShutter ? " ✓ shutter" : "")"
    }

    private func shutterSupportText(_ format: CaptureProbeFormat) -> String {
        CaptureProbeFormat.testedShutters.map { seconds in
            "1/\(Int((1 / seconds).rounded())) \(format.shutterPrioritySupport[seconds] == true ? "✓" : "✗")"
        }.joined(separator: "  ")
    }
}

// MARK: - CaptureProbeRunOverlay

/// Full-screen state while the sequence runs, sized to read from 4 m. Tap anywhere to pause.
@available(iOS 27.0, *)
private struct CaptureProbeRunOverlay: View {
    let state: CaptureProbeRunState
    let step: CaptureProbeRangeStep
    let stepCount: Int
    let onTap: () -> Void

    var body: some View {
        ZStack {
            background.ignoresSafeArea()
            VStack(spacing: 16) {
                Text("Clip \(step.number) of \(stepCount)")
                    .font(.title.weight(.semibold))
                Text("\(step.view.title) · \(step.title)")
                    .font(.title2)
                Spacer()
                Text(bigText)
                    .font(.system(size: 180, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .contentTransition(.numericText(countsDown: true))
                Text(caption)
                    .font(.title2.weight(.semibold))
                Spacer()
                Text("Tap to pause")
                    .font(.headline)
                    .opacity(0.8)
            }
            .foregroundStyle(.white)
            .multilineTextAlignment(.center)
            .padding(24)
        }
        .contentShape(Rectangle())
        .onTapGesture(perform: onTap)
        .animation(.default, value: state)
    }

    private var background: Color {
        switch state {
        case .recording: Color(red: 0.75, green: 0.1, blue: 0.1)
        case let .countdown(remaining) where remaining <= 3: Color(red: 0.9, green: 0.55, blue: 0.0)
        default: Color(red: 0.1, green: 0.4, blue: 0.2)
        }
    }

    private var bigText: String {
        switch state {
        case let .countdown(remaining): "\(remaining)"
        case .recording: "REC"
        default: ""
        }
    }

    private var caption: String {
        switch state {
        case .countdown: "Get to address"
        case .recording: "Swing"
        default: ""
        }
    }
}

// MARK: - CaptureProbePreview

@available(iOS 27.0, *)
private struct CaptureProbePreview: UIViewRepresentable {
    let session: CaptureProbeSession

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.session = session.session
        view.previewLayer.videoGravity = .resizeAspect
        return view
    }

    func updateUIView(_ uiView: PreviewView, context: Context) {}

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }
}
#endif
