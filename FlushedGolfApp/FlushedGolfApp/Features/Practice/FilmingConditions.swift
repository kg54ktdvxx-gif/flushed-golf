// MARK: - FilmingConditions.swift

// FlushedGolf - What could spoil a session before it starts: too little space, a hot phone, too
// little light for slow motion.
//
// Shown on the camera only when something is wrong, one plain line each, under the level and
// framing checks (Docs/APP_EXPERIENCE_PLAN_2026-11-17.md §3.2; Sportsbox and SwingVision warn about
// storage and heat before recording, 18 Nov 2026 research). A phone too full or too hot to record
// can't start a session.

import Foundation
import SwiftUI

// MARK: - FilmingConditions

@MainActor
@Observable
final class FilmingConditions {
    /// Free space for the swings, bytes; nil until read
    private(set) var freeBytes: Int64?
    private(set) var thermalState: ProcessInfo.ThermalState = ProcessInfo.processInfo.thermalState

    @ObservationIgnored private var thermalObserver: NSObjectProtocol?
    @ObservationIgnored private var refreshTask: Task<Void, Never>?

    /// Reads the space now and every 30 s, and follows the phone's temperature
    func start() {
        refreshStorage()
        thermalState = ProcessInfo.processInfo.thermalState
        if thermalObserver == nil {
            thermalObserver = NotificationCenter.default.addObserver(
                forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.thermalState = ProcessInfo.processInfo.thermalState }
            }
        }
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(30))
                self?.refreshStorage()
            }
        }
    }

    func stop() {
        refreshTask?.cancel()
        refreshTask = nil
        if let thermalObserver {
            NotificationCenter.default.removeObserver(thermalObserver)
        }
        thermalObserver = nil
    }

    private func refreshStorage() {
        guard let documents = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first,
              let values = try? documents.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let capacity = values.volumeAvailableCapacityForImportantUsage
        else { return }
        freeBytes = capacity
    }

    /// The problems to show, worst first
    func warnings(isLowLight: Bool) -> [Warning] {
        [Self.storage(freeBytes: freeBytes), Self.heat(thermalState), Self.light(isLowLight: isLowLight)]
            .compactMap(\.self)
    }

    /// Whether a session can start: not with the phone too full or too hot to record
    var blocksStart: Bool {
        Self.storage(freeBytes: freeBytes)?.blocks == true || Self.heat(thermalState)?.blocks == true
    }

    // MARK: - Rules

    struct Warning: Equatable {
        let text: String
        /// Recording would fail, so Start is off
        let blocks: Bool
    }

    /// A swing at 240 frames a second is about 8 s of 20 Mbit/s video: about 20 MB
    static let bytesPerSwing: Int64 = 20 * 1024 * 1024

    static func storage(freeBytes: Int64?) -> Warning? {
        guard let freeBytes else { return nil }
        // The recorder refuses to start below 50 MB (RollingSwingRecorder)
        if freeBytes < 100 * 1024 * 1024 {
            return Warning(text: "iPhone storage is full. Free some space to film.", blocks: true)
        }
        if freeBytes < 1024 * 1024 * 1024 {
            let swings = freeBytes / bytesPerSwing
            return Warning(text: "Space for about \(swings) swings. Free some space for a long session.", blocks: false)
        }
        return nil
    }

    static func heat(_ state: ProcessInfo.ThermalState) -> Warning? {
        switch state {
        case .critical:
            Warning(text: "Your iPhone is too hot to film. Let it cool in the shade.", blocks: true)
        case .serious:
            Warning(text: "Your iPhone is hot. Take it out of its case and keep it in the shade.", blocks: false)
        default:
            nil
        }
    }

    static func light(isLowLight: Bool) -> Warning? {
        isLowLight ? Warning(text: "Too dark for slow motion. Film in brighter light.", blocks: false) : nil
    }
}
