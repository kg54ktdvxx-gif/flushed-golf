import Foundation
import MetricKit
import OSLog

// MARK: - MetricsService

/// Service for collecting app diagnostics and performance metrics via MetricKit.
/// Automatically receives crash reports, hang diagnostics, and performance data.
@MainActor
final class MetricsService: NSObject {
    static let shared = MetricsService()

    private let logger = Logger(subsystem: "com.flushedgolf.app", category: "Metrics")

    override private init() {
        super.init()
    }

    /// Start receiving MetricKit payloads. Call once at app launch.
    func start() {
        MXMetricManager.shared.add(self)
        logger.info("MetricKit subscriber registered")

        // Thermal state monitoring
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(handleThermalStateChange),
            name: ProcessInfo.thermalStateDidChangeNotification,
            object: nil
        )

        // Log initial state
        handleThermalStateChange()
    }

    /// Stop receiving MetricKit payloads.
    func stop() {
        MXMetricManager.shared.remove(self)
        NotificationCenter.default.removeObserver(self)
        logger.info("MetricKit subscriber removed")
    }

    /// Not tied to the main actor: the system posts the thermal notification on a background
    /// queue, and a main-actor method called there traps (`_checkExpectedExecutor`). That crashed
    /// the app on the iPhone 17 Pro Max 39 s and 72 s into every-frame analysis on 15 Nov 2026,
    /// when the phone first warmed up. It only reads the state and logs.
    @objc
    private nonisolated func handleThermalStateChange() {
        let state = ProcessInfo.processInfo.thermalState
        let stateString = string(for: state)

        switch state {
        case .nominal:
            logger.info("Thermal State: \(stateString)")
        case .fair:
            logger.warning("Thermal State: \(stateString) - Performance may be slightly impacted")
        case .serious:
            logger.error("Thermal State: \(stateString) - Reduce workload immediately")
        case .critical:
            logger.fault("Thermal State: \(stateString) - CRITICAL! Cool down required")
        @unknown default:
            logger.info("Thermal State: Unknown")
        }
    }

    private nonisolated func string(for state: ProcessInfo.ThermalState) -> String {
        switch state {
        case .nominal: return "Nominal"
        case .fair: return "Fair"
        case .serious: return "Serious"
        case .critical: return "Critical"
        @unknown default: return "Unknown"
        }
    }
}

// MARK: MXMetricManagerSubscriber

extension MetricsService: MXMetricManagerSubscriber {
    /// Called when performance metrics are available (typically every 24 hours)
    nonisolated func didReceive(_ payloads: [MXMetricPayload]) {
        // Extract JSON data on nonisolated context to avoid sending non-Sendable payload
        let payloadData: [(json: Data, begin: Date, end: Date)] = payloads.map { payload in
            (payload.jsonRepresentation(), payload.timeStampBegin, payload.timeStampEnd)
        }
        Task { @MainActor in
            for data in payloadData {
                self.processMetricData(json: data.json, begin: data.begin, end: data.end)
            }
        }
    }

    /// Called immediately when diagnostic events occur (crashes, hangs)
    nonisolated func didReceive(_ payloads: [MXDiagnosticPayload]) {
        // Extract JSON data on nonisolated context to avoid sending non-Sendable payload
        let payloadData: [Data] = payloads.map { $0.jsonRepresentation() }
        Task { @MainActor in
            for json in payloadData {
                self.processDiagnosticData(json: json)
            }
        }
    }

    // MARK: - Private Processing

    private func processMetricData(json: Data, begin: Date, end: Date) {
        logger.info("Received metric payload for \(begin) - \(end)")
        logger.info("Metric payload size: \(json.count) bytes")

        // Save the raw JSON for analysis
        savePayload(json, type: "metric", date: end)
    }

    private func processDiagnosticData(json: Data) {
        logger.warning("Received diagnostic payload (\(json.count) bytes)")

        // Parse JSON to extract key diagnostic info for logging
        if let parsed = try? JSONSerialization.jsonObject(with: json) as? [String: Any] {
            // Check for crashes
            if let crashes = parsed["crashDiagnostics"] as? [[String: Any]] {
                for crash in crashes {
                    if let reason = crash["terminationReason"] as? String {
                        logger.error("CRASH: \(reason)")
                    }
                    if let exceptionType = crash["exceptionType"] as? Int {
                        logger.error("Exception type: \(exceptionType)")
                    }
                    if let signal = crash["signal"] as? Int {
                        logger.error("Signal: \(signal)")
                    }
                }
            }

            // Check for hangs
            if let hangs = parsed["hangDiagnostics"] as? [[String: Any]] {
                for hang in hangs {
                    if let duration = hang["hangDuration"] as? String {
                        logger.warning("HANG detected: \(duration)")
                    }
                }
            }

            // Check for CPU exceptions
            if let cpuExceptions = parsed["cpuExceptionDiagnostics"] as? [[String: Any]] {
                logger.warning("CPU exception count: \(cpuExceptions.count)")
            }

            // Check for disk write exceptions
            if let diskExceptions = parsed["diskWriteExceptionDiagnostics"] as? [[String: Any]] {
                logger.warning("Disk write exception count: \(diskExceptions.count)")
            }
        }

        // Save the raw JSON for detailed analysis
        savePayload(json, type: "diagnostic", date: Date())
    }

    /// Save payload to documents directory for manual inspection if needed
    private func savePayload(_ data: Data, type: String, date: Date) {
        guard let documentsURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
        else { return }
        let metricsDir = documentsURL.appendingPathComponent("MetricKit", isDirectory: true)

        // Create directory if needed
        try? FileManager.default.createDirectory(at: metricsDir, withIntermediateDirectories: true)

        // Create filename with timestamp
        let formatter = ISO8601DateFormatter()
        let timestamp = formatter.string(from: date)
        let filename = "\(type)_\(timestamp).json"
        let fileURL = metricsDir.appendingPathComponent(filename)

        do {
            try data.write(to: fileURL)
            logger.debug("Saved \(type) payload to \(filename)")
        } catch {
            logger.error("Failed to save payload: \(error.localizedDescription)")
        }
    }
}
