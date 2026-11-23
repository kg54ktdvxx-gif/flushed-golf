import Foundation
import SwiftData
import SwiftUI

/// Singleton store for VideoPlayerViewModel instances
/// Prevents creating duplicate ViewModels for the same swing
@MainActor
final class ViewModelStore {
    static let shared = ViewModelStore()

    private var viewModels: [UUID: VideoPlayerViewModel] = [:]
    private let maxCacheSize = 5 // Keep last 5 view models in memory
    private var accessOrder: [UUID] = []

    private init() {}

    /// Get existing ViewModel or create new one for the given swing
    func getOrCreateViewModel(for swing: RecordedSwing) -> VideoPlayerViewModel {
        let swingID = swing.id

        // Return existing ViewModel if available
        if let existing = viewModels[swingID] {
            AppLog.ui.debug("ViewModelStore: Reusing existing ViewModel for swing \(swingID, privacy: .public)")
            // Update access order (LRU)
            accessOrder.removeAll { $0 == swingID }
            accessOrder.append(swingID)
            // The swing may have been analysed since this view model read it
            existing.reloadAnalysisIfChanged()
            return existing
        }

        // Create new ViewModel
        AppLog.ui.debug("ViewModelStore: Creating new ViewModel for swing \(swingID, privacy: .public)")
        let viewModel = VideoPlayerViewModel(swing: swing)
        viewModels[swingID] = viewModel
        accessOrder.append(swingID)

        // Evict oldest if cache is full
        if accessOrder.count > maxCacheSize {
            let oldestID = accessOrder.removeFirst()
            AppLog.ui.debug("ViewModelStore: Evicting old ViewModel for swing \(oldestID, privacy: .public)")
            viewModels[oldestID]?.cleanup()
            viewModels.removeValue(forKey: oldestID)
        }

        return viewModel
    }

    /// Remove a specific ViewModel from cache (call when swing is deleted)
    func removeViewModel(for swingID: UUID) {
        viewModels[swingID]?.cleanup()
        viewModels.removeValue(forKey: swingID)
        accessOrder.removeAll { $0 == swingID }
        AppLog.ui.debug("ViewModelStore: Removed ViewModel for swing \(swingID, privacy: .public)")
    }

    /// Clear all cached ViewModels
    func clearAll() {
        viewModels.values.forEach { $0.cleanup() }
        viewModels.removeAll()
        accessOrder.removeAll()
        AppLog.ui.debug("ViewModelStore: Cleared all ViewModels")
    }

    /// Get cache stats for debugging
    func stats() -> String {
        "ViewModelStore: \(viewModels.count) cached, LRU: \(accessOrder.map { $0.uuidString.prefix(8) }.joined(separator: ", "))"
    }
}
