import SwiftUI

// MARK: - BrandConfig

// The brand colours the older (pre-studio) screens read through `AppColors`. The white-label
// Titleist demo, its equipment catalogue and the fitting copy were removed with the fitting
// feature in stage 8 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026).

protocol BrandConfig {
    static var primaryColor: UInt { get }
    static var primaryDarkColor: UInt { get }
    static var backgroundDarkColor: UInt { get }
    static var backgroundLightColor: UInt { get }
    static var surfaceInputColor: UInt { get }
    static var accentGoldColor: UInt { get }
    static var successColor: UInt { get }
    static var gradientStartColor: UInt { get }
    static var gradientEndColor: UInt { get }
}

// MARK: - Brand

enum Brand {
    static let config: any BrandConfig.Type = FlushedBrand.self
}
