// MARK: - CaptureProbeSidecar.swift

// Decodable copy of the capture-probe sidecar written by the iPhone app
// (`CaptureProbeClipRecord` in FlushedGolfApp/.../Capture/Probe/CaptureProbeSession.swift).
// The app type is not in FlushedGolfCore, so the CLI carries its own mirror.
// Only the fields the evaluation uses are required; everything else is optional so an
// older or partial sidecar still loads.

import Foundation

// MARK: - CaptureProbeExposureSample

struct CaptureProbeExposureSample: Decodable {
    /// Seconds from recording start.
    let time: Double
    /// Exposure duration in seconds.
    let exposureDuration: Double
    let iso: Float
    let lensAperture: Float?
    let exposureTargetOffset: Float?
}

// MARK: - CaptureProbeSidecar

struct CaptureProbeSidecar: Decodable {
    let recordedAt: Date?
    let deviceModel: String?
    let systemVersion: String?
    let movieFile: String?
    let width: Int?
    let height: Int?
    let requestedFrameRate: Double?
    let pixelFormat: String?
    /// "Auto" or "1/N".
    let requestedShutter: String?
    let shutterPriorityAccepted: Bool?
    let thermalStateAtStart: String?
    /// Range-sequence step ("dtl_driver", "faceon_wedge"); absent on manual clips and clips before 1 Nov 2026.
    let clipLabel: String?
    let exposureSamples: [CaptureProbeExposureSample]?

    /// Exposure duration in seconds parsed from `requestedShutter` ("1/2000" → 0.0005).
    /// nil for "Auto" or anything unparseable.
    var requestedExposureSeconds: Double? {
        guard let requestedShutter else { return nil }
        return CaptureProbeSidecar.parseShutter(requestedShutter)
    }

    /// Parse a shutter string: "1/N" or a plain number of seconds.
    static func parseShutter(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("1/") {
            guard let denominator = Double(trimmed.dropFirst(2)), denominator > 0 else { return nil }
            return 1.0 / denominator
        }
        if let seconds = Double(trimmed), seconds > 0, seconds < 1 {
            return seconds
        }
        return nil
    }

    /// Sample nearest in time to `time` (seconds from recording start).
    func nearestSample(to time: Double) -> CaptureProbeExposureSample? {
        guard let samples = exposureSamples, !samples.isEmpty else { return nil }
        return samples.min { abs($0.time - time) < abs($1.time - time) }
    }

    /// Samples whose time lies within [start, end]. Falls back to the nearest sample to the
    /// window midpoint when none fall inside (short windows at 10 Hz sampling).
    func samples(in start: Double, _ end: Double) -> [CaptureProbeExposureSample] {
        guard let samples = exposureSamples, !samples.isEmpty else { return [] }
        let inside = samples.filter { $0.time >= start && $0.time <= end }
        if !inside.isEmpty { return inside }
        if let nearest = nearestSample(to: (start + end) / 2) { return [nearest] }
        return []
    }
}

// MARK: - Loading

enum SidecarLoadError: Error, CustomStringConvertible {
    case notFound(String)
    case notASidecar(String, String)

    var description: String {
        switch self {
        case let .notFound(path):
            "Sidecar not found: \(path)"
        case let .notASidecar(path, reason):
            "Sidecar at \(path) is not a capture-probe record: \(reason)"
        }
    }
}

/// Resolve the sidecar path for `--sidecar auto|<path>`.
func resolveSidecarPath(option: String, videoURL: URL) -> URL {
    if option == "auto" {
        return videoURL.deletingPathExtension().appendingPathExtension("json")
    }
    return URL(fileURLWithPath: option).standardizedFileURL
}

/// Load and validate a sidecar. A JSON file that decodes but has none of the capture-probe
/// fields (e.g. a SwingAnalysisResult export sitting next to the clip) is rejected so the
/// evaluation does not silently treat it as exposure data.
func loadSidecar(at url: URL) throws -> CaptureProbeSidecar {
    guard FileManager.default.fileExists(atPath: url.path) else {
        throw SidecarLoadError.notFound(url.path)
    }
    let data = try Data(contentsOf: url)
    let decoder = JSONDecoder()
    decoder.dateDecodingStrategy = .iso8601
    let record: CaptureProbeSidecar
    do {
        record = try decoder.decode(CaptureProbeSidecar.self, from: data)
    } catch {
        throw SidecarLoadError.notASidecar(url.path, "\(error)")
    }
    guard record.requestedShutter != nil || record.exposureSamples != nil || record.requestedFrameRate != nil else {
        throw SidecarLoadError.notASidecar(url.path, "no requestedShutter/exposureSamples/requestedFrameRate keys")
    }
    return record
}

// MARK: - Formatting

/// Format an exposure duration as "1/N".
func formatShutter(_ seconds: Double) -> String {
    guard seconds > 0 else { return "n/a" }
    let denominator = 1.0 / seconds
    if denominator >= 10 {
        return "1/\(Int(denominator.rounded()))"
    }
    return String(format: "%.3fs", seconds)
}
