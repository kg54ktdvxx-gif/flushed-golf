import CoreMedia
import FlushedGolfCore
import Foundation
import os
import SwiftData

// MARK: - RecordedSwing

@Model
final class RecordedSwing {
    var id: UUID

    /// Store just the filename, not the full path (app container path changes on reinstall)
    var videoFileName: String = ""

    @Attribute(.externalStorage)
    var thumbnail: Data?

    // Metadata
    var frameRate: Double
    var duration: TimeInterval
    var resolutionWidth: Double
    var resolutionHeight: Double
    var fileSize: Int64
    var codec: String

    /// Computed property that always returns the correct URL based on current Documents directory
    /// Validates filename to prevent path traversal attacks
    @Transient
    var videoURL: URL {
        guard let documentsPath = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first else {
            return URL(fileURLWithPath: "/invalid")
        }
        // Sanitize filename to prevent path traversal
        let sanitizedFilename = sanitizeFilename(videoFileName)
        return documentsPath.appendingPathComponent(sanitizedFilename)
    }

    /// Sanitizes a filename to prevent path traversal attacks
    /// - Parameter filename: The raw filename to sanitize
    /// - Returns: A safe filename with path traversal characters removed
    private func sanitizeFilename(_ filename: String) -> String {
        // Extract just the filename component (removes any directory path)
        let lastComponent = (filename as NSString).lastPathComponent
        // Remove any remaining path traversal patterns
        let sanitized = lastComponent
            .replacingOccurrences(of: "..", with: "")
            .replacingOccurrences(of: "/", with: "")
            .replacingOccurrences(of: "\\", with: "")
        // Ensure we have a valid filename, fallback to a safe default
        return sanitized.isEmpty ? "invalid_video.mov" : sanitized
    }

    /// Computed property for CGSize
    @Transient
    var resolution: CGSize {
        get { CGSize(width: resolutionWidth, height: resolutionHeight) }
        set {
            resolutionWidth = newValue.width
            resolutionHeight = newValue.height
        }
    }

    /// Analysis results (populated after processing)
    @Attribute(.externalStorage)
    var poses: Data? // Encoded [FrameKeypoints]
    @Attribute(.externalStorage)
    var clubs: Data? // Encoded [ClubDetection]
    @Attribute(.externalStorage)
    var phases: Data? // Encoded [SwingPhaseDetection]
    @Attribute(.externalStorage)
    var balls: Data? // Encoded [BallDetection] - ball position tracking

    /// Biomechanics results (populated asynchronously after 2D processing)
    @Attribute(.externalStorage)
    var poses3D: Data? // Encoded [FrameKeypoints3D] - lifted from 2D poses
    @Attribute(.externalStorage)
    var metrics: Data? // Encoded SwingMetrics - computed from 3D poses

    /// Centralized analysis result cache (V2 Architecture)
    /// Stores SwingAnalysisResult which contains frame-by-frame data
    @Attribute(.externalStorage)
    var analysisCache: Data?

    /// Pipeline performance metrics (encoded PipelineMetrics JSON)
    @Attribute(.externalStorage)
    var pipelineMetricsData: Data?

    // MARK: - Audio Impact Detection (iOS 26)

    /// Audio-detected impact timestamp (encoded as CMTime value)
    /// CMTime is stored as (value: Int64, timescale: Int32)
    var audioImpactTimeValue: Int64?

    /// Audio impact timestamp timescale
    var audioImpactTimeTimescale: Int32?

    /// Audio impact detection confidence (0-1)
    var audioImpactConfidence: Float?

    /// Fused impact detection data (combining audio + ML)
    /// Encoded FusedImpactDetection
    @Attribute(.externalStorage)
    var fusedImpactData: Data?

    /// Processing state (transient — not persisted to database)
    @Transient
    var isProcessing: Bool = false
    @Transient
    var processingProgress: Double = 0.0
    @Transient
    var processingStage: String? // e.g. "Analyzing pose...", "Detecting club..."

    /// Decoded metrics cache (transient — avoids JSONDecoder allocation on every access)
    @Transient
    private var _cachedMetrics: SwingMetrics?
    @Transient
    private var _cachedMetricsDataCount: Int = -1

    // User metadata
    var recordedAt: Date
    var club: String?
    var location: String?
    var notes: String?
    var cameraAngle: String? // "dtl" or "face_on" — matches DetectedCameraView rawValue
    /// Starred in the Swings tab. Defaulted so existing stores migrate without a schema plan.
    var isFavorite: Bool = false
    /// Drawings on the swing (encoded `SwingAnnotations`). Optional so existing stores migrate
    /// without a schema plan.
    var annotationsData: Data?
    /// Club path and coverage for the library tile (encoded `SwingPreview`), built from the analysis
    /// and cleared whenever the swing is analysed again
    var previewData: Data?
    /// No longer set or read. Until 19 Nov 2026 it marked the sample swing, a real video shipped
    /// in the app; the owner had it taken out. Kept so the store's schema doesn't change.
    var isSample: Bool = false

    /// "Call it first" (schema version 3, 20 Nov 2026): what the golfer said the swing felt like
    /// before seeing it, in a practice session. "good", "not", or nil when they did not say.
    var feelCall: String?

    /// Why the last analysis failed, kept across launches (schema version 5, 1 Dec 2026; audit A8):
    /// such a swing is not analysed again at every launch, and its screen says so. Nil when the
    /// analysis finished, or was only stopped part way (then it is finished later).
    var analysisFailure: String?

    init(videoURL: URL, frameRate: Double, duration: TimeInterval) {
        self.id = UUID()
        // Store just the filename, not the full path
        self.videoFileName = videoURL.lastPathComponent
        self.frameRate = frameRate
        self.duration = duration
        self.recordedAt = Date()
        self.resolutionWidth = 0
        self.resolutionHeight = 0
        self.fileSize = 0
        self.codec = ""
    }
}

// MARK: - Computed Properties

extension RecordedSwing {
    /// Decoded swing metrics from analysis, if available.
    /// Uses cached values to avoid JSONDecoder allocation on every access (e.g. during list scroll).
    var decodedMetrics: SwingMetrics? {
        guard let metricsData = metrics else {
            _cachedMetrics = nil
            _cachedMetricsDataCount = -1
            return nil
        }
        if metricsData.count == _cachedMetricsDataCount, let cached = _cachedMetrics {
            return cached
        }
        do {
            let decoded = try JSONDecoder().decode(SwingMetrics.self, from: metricsData)
            _cachedMetrics = decoded
            _cachedMetricsDataCount = metricsData.count
            return decoded
        } catch {
            FGLog.general.error("Failed to decode SwingMetrics: \(error)")
            _cachedMetrics = nil
            _cachedMetricsDataCount = metricsData.count
            return nil
        }
    }

    // MARK: - Audio Impact Properties

    /// Audio-detected impact time as CMTime
    @Transient
    var audioImpactTime: CMTime? {
        get {
            guard let value = audioImpactTimeValue,
                  let timescale = audioImpactTimeTimescale else {
                return nil
            }
            return CMTime(value: value, timescale: timescale)
        }
        set {
            if let time = newValue {
                audioImpactTimeValue = time.value
                audioImpactTimeTimescale = time.timescale
            } else {
                audioImpactTimeValue = nil
                audioImpactTimeTimescale = nil
            }
        }
    }

    /// Decoded fused impact detection, if available
    var decodedFusedImpact: FusedImpactDetection? {
        guard let data = fusedImpactData else { return nil }
        do {
            return try JSONDecoder().decode(FusedImpactDetection.self, from: data)
        } catch {
            FGLog.general.error("Failed to decode FusedImpactDetection: \(error)")
            return nil
        }
    }

    /// Whether audio impact data is available
    var hasAudioImpactData: Bool {
        audioImpactTimeValue != nil
    }

    /// Whether fused impact data is available
    var hasFusedImpactData: Bool {
        fusedImpactData != nil
    }

    /// Store audio impact detection
    func setAudioImpact(_ detection: AudioImpactDetection) {
        audioImpactTimeValue = detection.timestamp.value
        audioImpactTimeTimescale = detection.timestamp.timescale
        audioImpactConfidence = detection.confidence
    }

    /// Store fused impact detection
    func setFusedImpact(_ detection: FusedImpactDetection) {
        do {
            fusedImpactData = try JSONEncoder().encode(detection)
        } catch {
            FGLog.general.error("Failed to encode FusedImpactDetection: \(error)")
        }
    }

    var formattedDuration: String {
        let minutes = Int(duration) / 60
        let seconds = Int(duration) % 60
        return String(format: "%d:%02d", minutes, seconds)
    }

    var formattedFileSize: String {
        ByteCountFormatter.string(fromByteCount: fileSize, countStyle: .file)
    }

    var formattedResolution: String {
        "\(Int(resolution.width))x\(Int(resolution.height))"
    }

    /// User-friendly processing stage message
    var processingStageMessage: String {
        if let stage = processingStage {
            return stage
        }
        if isProcessing {
            return String(localized: "Analysing…", comment: "Processing state")
        }
        return ""
    }
}

// MARK: - Club

extension RecordedSwing {
    /// The swing's club as one of the three groups the app works in. `club` holds the group's
    /// name; older swings hold a full club name, which is read into its group.
    var clubCategory: SimplifiedClubCategory? {
        get { club.flatMap { SimplifiedClubCategory(rawValue: $0) ?? SimplifiedClubCategory(clubName: $0) } }
        set { club = newValue?.rawValue }
    }
}

// MARK: - Camera view

extension RecordedSwing {
    /// Where the camera stood: set in Film, changed on Swings, or detected by the analysis when
    /// it was empty (`VideoProcessingService`); `.unknown` when none of them set it. Tempo is
    /// compared only within one view (`TempoByView`).
    var cameraView: DetectedCameraView {
        DetectedCameraView(rawValue: cameraAngle ?? "") ?? .unknown
    }
}
