// MARK: - LocalizationManager.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.

import Foundation
import SwiftUI

/// Manages application-wide localization settings.
/// Allows dynamic language switching and provides helpers for localized strings.
@MainActor
@Observable
public final class LocalizationManager {
    public static let shared = LocalizationManager()

    /// The currently selected language code (e.g., "en", "es", "ja")
    /// Defaults to the system's first preferred language or "en"
    public var currentLanguage: String = "en" {
        didSet {
            if oldValue != currentLanguage {
                hasChangedLanguage = true
                UserDefaults.standard.set(currentLanguage, forKey: "selectedLanguage")
            }
        }
    }

    /// Tracks if language has changed (shows restart notice)
    public var hasChangedLanguage: Bool = false

    /// Returns display name for current language
    public var currentLanguageDisplayName: String {
        Language(rawValue: currentLanguage)?.displayName ?? "English"
    }

    private init() {
        if let saved = UserDefaults.standard.string(forKey: "selectedLanguage") {
            self.currentLanguage = saved
        } else {
            // Fallback to system
            let system = Locale.current.language.languageCode?.identifier ?? "en"
            self.currentLanguage = system
        }
    }

    /// Supported languages
    public enum Language: String, CaseIterable, Identifiable {
        case english = "en"
        case spanish = "es"
        case japanese = "ja"
        case korean = "ko"
        case chineseSimplified = "zh-Hans"
        case german = "de"
        case french = "fr"

        public var id: String {
            rawValue
        }

        public var displayName: String {
            switch self {
            case .english: "English"
            case .spanish: "Español"
            case .japanese: "日本語"
            case .korean: "한국어"
            case .chineseSimplified: "简体中文"
            case .german: "Deutsch"
            case .french: "Français"
            }
        }
    }

    /// Returns the localized string for a given key, forcing the selected language bundle
    /// logic if we were doing custom runtime switching.
    /// Note: SwiftUI automatically handles View localization if layout direction matches.
    /// This helper is useful for manual string lookups (e.g. in ViewModels).
    public func localizedString(_ key: String, comment: String = "") -> String {
        // In a real generic implementation, we'd load the bundle for the specific path.
        // For standard usages, NSLocalizedString uses main bundle.
        // To support dynamic switching without restart, we often need to manually load bundles.

        guard let path = Bundle.main.path(forResource: currentLanguage, ofType: "lproj"),
              let bundle = Bundle(path: path) else {
            // Fallback to Base or En
            return NSLocalizedString(key, comment: comment)
        }

        return NSLocalizedString(key, tableName: nil, bundle: bundle, value: "", comment: comment)
    }
}
