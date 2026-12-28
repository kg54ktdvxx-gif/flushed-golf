// MARK: - CaptureProbeSession.swift

// FlushedGolf - Capture probe (Phase 0 of Docs/TRACKING_RD_PLAN.md)
//
// A diagnostic capture session, separate from CameraService, that answers the questions
// Apple's documentation does not: which formats on THIS phone allow a fixed fast shutter with
// auto ISO (iOS 27 shutter priority), whether low-light noise reduction can be turned off at
// high frame rates, and what exposure the camera actually used during a swing.
// Clips and their settings are written to Documents/CaptureProbe for analysis on the Mac.

// A developer tool, opened only from Settings › Developer in debug builds: left out of release builds.
#if DEBUG
import AVFoundation
import Foundation
import UIKit

// MARK: - CaptureProbeFormat

/// One camera format with the probe's capability checks already evaluated.
@available(iOS 27.0, *)
struct CaptureProbeFormat: Identifiable, Hashable {
    /// Shutter durations the probe tests on every format, in seconds.
    static let testedShutters: [Double] = [1.0 / 500, 1.0 / 1000, 1.0 / 2000, 1.0 / 4000]

    let id: Int
    let format: AVCaptureDevice.Format
    let width: Int
    let height: Int
    let maxFrameRate: Double
    let pixelFormat: String
    let isBinned: Bool
    let minExposureDuration: Double
    let maxExposureDuration: Double
    let minISO: Float
    let maxISO: Float
    let supportsLowLightNoiseReduction: Bool
    /// Shutter duration (s) → whether `setExposureModeCustom(lensAperture: auto, duration:, iso: auto)` is accepted.
    let shutterPrioritySupport: [Double: Bool]

    var label: String { "\(width)×\(height) @ \(Int(maxFrameRate)) fps" }

    var supportsAnyFixedShutter: Bool { shutterPrioritySupport.values.contains(true) }

    static func == (lhs: Self, rhs: Self) -> Bool { lhs.id == rhs.id }
    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

// MARK: - CaptureProbeShutter

@available(iOS 27.0, *)
enum CaptureProbeShutter: Hashable, CaseIterable, Identifiable {
    case auto
    case fixed(Double)

    static var allCases: [CaptureProbeShutter] {
        [.auto] + CaptureProbeFormat.testedShutters.map { .fixed($0) }
    }

    var id: String { label }

    var label: String {
        switch self {
        case .auto: "Auto"
        case let .fixed(seconds): "1/\(Int((1.0 / seconds).rounded()))"
        }
    }

    var seconds: Double? {
        if case let .fixed(seconds) = self { return seconds }
        return nil
    }
}

// MARK: - CaptureProbeExposureSample

@available(iOS 27.0, *)
struct CaptureProbeExposureSample: Codable {
    let time: Double
    let exposureDuration: Double
    let iso: Float
    let lensAperture: Float
    let exposureTargetOffset: Float
}

// MARK: - CaptureProbeClipRecord

/// Sidecar JSON written next to every clip, so the Mac analysis knows exactly how it was shot.
@available(iOS 27.0, *)
struct CaptureProbeClipRecord: Codable {
    let recordedAt: Date
    let deviceModel: String
    let systemVersion: String
    let movieFile: String
    let width: Int
    let height: Int
    let requestedFrameRate: Double
    let pixelFormat: String
    let requestedShutter: String
    let shutterPriorityAccepted: Bool
    let subjectMotionSignalEnabled: Bool
    let lowLightNoiseReductionSupported: Bool
    let lowLightNoiseReductionEnabled: Bool
    let videoStabilization: String
    let thermalStateAtStart: String
    /// Range-sequence step label ("dtl_driver", "faceon_wedge"); nil for a manual clip.
    let clipLabel: String?
    var exposureSamples: [CaptureProbeExposureSample]
}

// MARK: - CaptureProbeSettings

@available(iOS 27.0, *)
struct CaptureProbeSettings: Equatable {
    var formatID: Int?
    var shutter: CaptureProbeShutter = .auto
    var subjectMotionSignal = false
    var disableLowLightNoiseReduction = true
}

// MARK: - CaptureProbeLiveState

@available(iOS 27.0, *)
struct CaptureProbeLiveState: Equatable {
    var exposureDuration: Double = 0
    var iso: Float = 0
    var lensAperture: Float = 0
    var shutterPriorityAccepted = false
    var noiseReductionSupported = false
    var noiseReductionEnabled = false
    var activeSignals: [String] = []
    var thermalState = ""
    var statusMessage = ""
}

// MARK: - CaptureProbeSession

/// Owns the AVCaptureSession. All methods run on the session queue; results are delivered on the main actor.
@available(iOS 27.0, *)
final class CaptureProbeSession: NSObject, @unchecked Sendable {
    let session = AVCaptureSession()
    private let queue = DispatchQueue(label: "com.flushedgolf.captureprobe")
    private var device: AVCaptureDevice?
    private var movieOutput: AVCaptureMovieFileOutput?
    private var sampleTimer: DispatchSourceTimer?
    private var samples: [CaptureProbeExposureSample] = []
    private var recordingStart: Date?
    private var pendingRecord: CaptureProbeClipRecord?
    private var recordingContinuation: CheckedContinuation<URL, any Error>?

    private(set) var formats: [CaptureProbeFormat] = []
    private(set) var appliedSettings = CaptureProbeSettings()

    static let clipsDirectory: URL = {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("CaptureProbe", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()

    // MARK: Formats

    /// Enumerate the back wide camera's video formats and test shutter priority on each.
    func enumerateFormats() async -> [CaptureProbeFormat] {
        await withCheckedContinuation { continuation in
            queue.async {
                guard let camera = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back) else {
                    continuation.resume(returning: [])
                    return
                }
                self.device = camera
                var result: [CaptureProbeFormat] = []
                for (index, format) in camera.formats.enumerated() {
                    let dims = CMVideoFormatDescriptionGetDimensions(format.formatDescription)
                    let maxFPS = format.videoSupportedFrameRateRanges.map(\.maxFrameRate).max() ?? 0
                    guard maxFPS >= 30, dims.height >= 720 else { continue }
                    let subType = CMFormatDescriptionGetMediaSubType(format.formatDescription)
                    var support: [Double: Bool] = [:]
                    for shutter in CaptureProbeFormat.testedShutters {
                        support[shutter] = format.supportsExposureModeCustom(
                            lensAperture: AVCaptureDevice.autoLensAperture,
                            duration: CMTime(seconds: shutter, preferredTimescale: 1_000_000),
                            iso: AVCaptureDevice.autoISO
                        )
                    }
                    result.append(CaptureProbeFormat(
                        id: index,
                        format: format,
                        width: Int(dims.width),
                        height: Int(dims.height),
                        maxFrameRate: maxFPS,
                        pixelFormat: Self.fourCC(subType),
                        isBinned: format.isVideoBinned,
                        minExposureDuration: format.minExposureDuration.seconds,
                        maxExposureDuration: format.maxExposureDuration.seconds,
                        minISO: format.minISO,
                        maxISO: format.maxISO,
                        supportsLowLightNoiseReduction: format.isLowLightVideoNoiseReductionSupported,
                        shutterPrioritySupport: support
                    ))
                }
                // Highest frame rate first, then largest frame
                result.sort { ($0.maxFrameRate, $0.width * $0.height) > ($1.maxFrameRate, $1.width * $1.height) }
                self.formats = result
                continuation.resume(returning: result)
            }
        }
    }

    /// Plain-text report of every format, for sharing from the phone.
    func formatReport() -> String {
        var lines: [String] = []
        lines.append("Capture probe format report")
        lines.append("Device: \(Self.deviceModelIdentifier()) iOS \(Self.systemVersion())")
        lines.append("Camera: back wide. Shutter priority = setExposureModeCustom(lensAperture: auto, duration: X, iso: auto)")
        lines.append("")
        for f in formats {
            let shutters = CaptureProbeFormat.testedShutters.map { s in
                "1/\(Int((1 / s).rounded()))=\(f.shutterPrioritySupport[s] == true ? "Y" : "n")"
            }.joined(separator: " ")
            lines.append(
                "\(f.label) \(f.pixelFormat)\(f.isBinned ? " binned" : "") | exposure \(Self.fraction(f.minExposureDuration))–\(Self.fraction(f.maxExposureDuration)) s | ISO \(Int(f.minISO))–\(Int(f.maxISO)) | NR \(f.supportsLowLightNoiseReduction ? "Y" : "n") | shutter priority: \(shutters)"
            )
        }
        return lines.joined(separator: "\n")
    }

    // MARK: Configure

    /// Build the session for the chosen format and settings. Returns the live state after configuration.
    func configure(_ settings: CaptureProbeSettings) async throws -> CaptureProbeLiveState {
        try await withCheckedThrowingContinuation { continuation in
            queue.async {
                do {
                    continuation.resume(returning: try self.configureOnQueue(settings))
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    private func configureOnQueue(_ settings: CaptureProbeSettings) throws -> CaptureProbeLiveState {
        guard let camera = device, let probeFormat = formats.first(where: { $0.id == settings.formatID }) else {
            throw CaptureProbeError.noFormat
        }
        var state = CaptureProbeLiveState()

        if session.isRunning { session.stopRunning() }
        session.beginConfiguration()
        session.inputs.forEach(session.removeInput)
        session.outputs.forEach(session.removeOutput)
        session.sessionPreset = .inputPriority

        let input = try AVCaptureDeviceInput(device: camera)
        guard session.canAddInput(input) else { throw CaptureProbeError.configuration("cannot add camera input") }
        session.addInput(input)

        try camera.lockForConfiguration()
        camera.activeFormat = probeFormat.format
        let frameDuration = CMTime(value: 1, timescale: CMTimeScale(probeFormat.maxFrameRate))
        camera.activeVideoMinFrameDuration = frameDuration
        camera.activeVideoMaxFrameDuration = frameDuration
        camera.unlockForConfiguration()

        let output = AVCaptureMovieFileOutput()
        guard session.canAddOutput(output) else { throw CaptureProbeError.configuration("cannot add movie output") }
        session.addOutput(output)
        movieOutput = output

        if let connection = output.connection(with: .video) {
            if connection.isVideoRotationAngleSupported(90) { connection.videoRotationAngle = 90 }
            // Stabilization crops and can resample; keep the probe clips raw
            if connection.isVideoStabilizationSupported { connection.preferredVideoStabilizationMode = .off }
            // Must be set before commit: the session enables NR automatically on commit otherwise
            connection.automaticallyEnablesLowLightVideoNoiseReduction = !settings.disableLowLightNoiseReduction
        }
        session.commitConfiguration()

        if let connection = output.connection(with: .video) {
            state.noiseReductionSupported = connection.isLowLightVideoNoiseReductionSupported
            if settings.disableLowLightNoiseReduction, connection.isLowLightVideoNoiseReductionSupported {
                connection.isLowLightVideoNoiseReductionEnabled = false
            }
            state.noiseReductionEnabled = connection.isLowLightVideoNoiseReductionEnabled
        }

        session.startRunning()

        // Exposure: shutter priority or auto, plus the subject-motion signal
        try camera.lockForConfiguration()
        defer { camera.unlockForConfiguration() }

        if camera.supportedExposureSignals.contains(.subjectMotion) {
            camera.automaticallyEnablesExposureSignals = false
            var signals = camera.enabledExposureSignals
            if settings.subjectMotionSignal { signals.insert(.subjectMotion) } else { signals.remove(.subjectMotion) }
            camera.enabledExposureSignals = signals
        }
        state.activeSignals = camera.activeExposureSignals.map(\.rawValue).sorted()

        if let seconds = settings.shutter.seconds {
            let duration = CMTime(seconds: seconds, preferredTimescale: 1_000_000)
            if probeFormat.format.supportsExposureModeCustom(
                lensAperture: AVCaptureDevice.autoLensAperture, duration: duration, iso: AVCaptureDevice.autoISO
            ) {
                camera.setExposureModeCustom(
                    lensAperture: AVCaptureDevice.autoLensAperture, duration: duration, iso: AVCaptureDevice.autoISO
                )
                state.shutterPriorityAccepted = true
                state.statusMessage = "Shutter locked at \(settings.shutter.label) s, ISO auto"
            } else {
                camera.exposureMode = .continuousAutoExposure
                state.statusMessage = "This format rejects shutter priority at \(settings.shutter.label); using auto exposure"
            }
        } else {
            camera.exposureMode = .continuousAutoExposure
            state.statusMessage = "Auto exposure"
        }

        appliedSettings = settings
        state.exposureDuration = camera.exposureDuration.seconds
        state.iso = camera.iso
        state.lensAperture = camera.lensAperture
        state.thermalState = Self.thermalLabel()
        return state
    }

    /// Current exposure readout, for the live display.
    func readExposure() -> CaptureProbeExposureSample? {
        guard let camera = device else { return nil }
        return CaptureProbeExposureSample(
            time: recordingStart.map { Date().timeIntervalSince($0) } ?? 0,
            exposureDuration: camera.exposureDuration.seconds,
            iso: camera.iso,
            lensAperture: camera.lensAperture,
            exposureTargetOffset: camera.exposureTargetOffset
        )
    }

    // MARK: Recording

    /// File-name stem shared by every clip recorded with these settings (and this label, if any).
    /// The timestamp is prepended at record time, so a step is "done" when a clip ends with this.
    static func clipSuffix(label: String?, format: CaptureProbeFormat, shutter: CaptureProbeShutter) -> String {
        let shutterPart = shutter.label.replacingOccurrences(of: "/", with: "-")
        let labelPart = label.map { "_\($0)" } ?? ""
        return "\(labelPart)_\(format.width)x\(format.height)_\(Int(format.maxFrameRate))fps_\(shutterPart)"
    }

    /// Record a clip of `duration` seconds and write its sidecar JSON. Returns the movie URL.
    /// `label` (a range-sequence step such as "dtl_driver") goes into the file name and the sidecar.
    func record(duration: TimeInterval, label: String? = nil) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            queue.async { [self] in
                guard let output = self.movieOutput, let camera = self.device,
                      let probeFormat = self.formats.first(where: { $0.id == self.appliedSettings.formatID }) else {
                    continuation.resume(throwing: CaptureProbeError.noFormat)
                    return
                }
                guard !output.isRecording else {
                    continuation.resume(throwing: CaptureProbeError.configuration("already recording"))
                    return
                }
                let name = Self.timestamp() + Self.clipSuffix(label: label, format: probeFormat, shutter: self.appliedSettings.shutter)
                let url = Self.clipsDirectory.appendingPathComponent("\(name).mov")

                let connection = output.connection(with: .video)
                self.pendingRecord = CaptureProbeClipRecord(
                    recordedAt: Date(),
                    deviceModel: Self.deviceModelIdentifier(),
                    systemVersion: Self.systemVersion(),
                    movieFile: url.lastPathComponent,
                    width: probeFormat.width,
                    height: probeFormat.height,
                    requestedFrameRate: probeFormat.maxFrameRate,
                    pixelFormat: probeFormat.pixelFormat,
                    requestedShutter: self.appliedSettings.shutter.label,
                    shutterPriorityAccepted: camera.exposureMode == .custom,
                    subjectMotionSignalEnabled: camera.activeExposureSignals.contains(.subjectMotion),
                    lowLightNoiseReductionSupported: connection?.isLowLightVideoNoiseReductionSupported ?? false,
                    lowLightNoiseReductionEnabled: connection?.isLowLightVideoNoiseReductionEnabled ?? false,
                    videoStabilization: connection.map { "\($0.activeVideoStabilizationMode.rawValue)" } ?? "n/a",
                    thermalStateAtStart: Self.thermalLabel(),
                    clipLabel: label,
                    exposureSamples: []
                )
                self.samples = []
                self.recordingStart = Date()
                self.recordingContinuation = continuation

                let timer = DispatchSource.makeTimerSource(queue: self.queue)
                timer.schedule(deadline: .now(), repeating: .milliseconds(100))
                timer.setEventHandler { [weak self] in
                    guard let self, let sample = self.readExposure() else { return }
                    self.samples.append(sample)
                }
                timer.resume()
                self.sampleTimer = timer

                output.maxRecordedDuration = CMTime(seconds: duration, preferredTimescale: 600)
                output.startRecording(to: url, recordingDelegate: self)
            }
        }
    }

    func stopRecording() {
        queue.async { self.movieOutput?.stopRecording() }
    }

    func stop() {
        queue.async {
            self.sampleTimer?.cancel()
            self.sampleTimer = nil
            if self.session.isRunning { self.session.stopRunning() }
        }
    }

    /// Clips already on disk, newest first.
    static func recordedClips() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: clipsDirectory, includingPropertiesForKeys: [.creationDateKey]
        )) ?? []
        return urls.filter { $0.pathExtension == "mov" }.sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    // MARK: Helpers

    static func deviceModelIdentifier() -> String {
        var systemInfo = utsname()
        uname(&systemInfo)
        return withUnsafePointer(to: &systemInfo.machine) {
            $0.withMemoryRebound(to: CChar.self, capacity: 1) { String(cString: $0) }
        }
    }

    /// "27.1" or "27.1.2", as UIDevice reports it. UIDevice is main-actor only and this runs on the
    /// capture queue; ProcessInfo is safe from any thread.
    static func systemVersion() -> String {
        let version = ProcessInfo.processInfo.operatingSystemVersion
        let base = "\(version.majorVersion).\(version.minorVersion)"
        return version.patchVersion > 0 ? "\(base).\(version.patchVersion)" : base
    }

    static func thermalLabel() -> String {
        switch ProcessInfo.processInfo.thermalState {
        case .nominal: "nominal"
        case .fair: "fair"
        case .serious: "serious"
        case .critical: "critical"
        @unknown default: "unknown"
        }
    }

    static func fraction(_ seconds: Double) -> String {
        guard seconds > 0 else { return "0" }
        return seconds >= 1 ? String(format: "%.1f", seconds) : "1/\(Int((1 / seconds).rounded()))"
    }

    private static func fourCC(_ code: FourCharCode) -> String {
        let bytes = [UInt8(code >> 24 & 0xFF), UInt8(code >> 16 & 0xFF), UInt8(code >> 8 & 0xFF), UInt8(code & 0xFF)]
        return String(bytes: bytes, encoding: .ascii) ?? String(code)
    }

    private static func timestamp() -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        return formatter.string(from: Date())
    }
}

// MARK: - AVCaptureFileOutputRecordingDelegate

@available(iOS 27.0, *)
extension CaptureProbeSession: AVCaptureFileOutputRecordingDelegate {
    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: (any Error)?
    ) {
        queue.async {
            self.sampleTimer?.cancel()
            self.sampleTimer = nil
            self.recordingStart = nil
            let continuation = self.recordingContinuation
            self.recordingContinuation = nil

            // Hitting maxRecordedDuration reports an error whose userInfo says the recording finished normally
            if let error, (error as NSError).userInfo[AVErrorRecordingSuccessfullyFinishedKey] as? Bool != true {
                try? FileManager.default.removeItem(at: outputFileURL)
                continuation?.resume(throwing: error)
                return
            }

            if var record = self.pendingRecord {
                record.exposureSamples = self.samples
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
                encoder.dateEncodingStrategy = .iso8601
                let sidecar = outputFileURL.deletingPathExtension().appendingPathExtension("json")
                try? (try? encoder.encode(record))?.write(to: sidecar)
            }
            self.pendingRecord = nil
            continuation?.resume(returning: outputFileURL)
        }
    }
}

// MARK: - CaptureProbeError

@available(iOS 27.0, *)
enum CaptureProbeError: LocalizedError {
    case noFormat
    case configuration(String)

    var errorDescription: String? {
        switch self {
        case .noFormat: "No camera format selected"
        case let .configuration(detail): "Camera configuration failed: \(detail)"
        }
    }
}
#endif
