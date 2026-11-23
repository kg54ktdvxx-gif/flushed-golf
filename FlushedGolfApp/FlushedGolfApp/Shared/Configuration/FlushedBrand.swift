import Foundation

// MARK: - FlushedGolf Brand Configuration

// Default brand values extracted from existing hardcoded colors and copy.
// FlushedGolf works exactly as before — no behavior change.

enum FlushedBrand: BrandConfig {
    // MARK: - Colors

    static let primaryColor: UInt = 0x2D5A3D // Deep forest green
    static let primaryDarkColor: UInt = 0x1F3F2B // Pressed/active state
    static let backgroundDarkColor: UInt = 0xF7F4EF // Warm cream
    static let backgroundLightColor: UInt = 0xF7F4EF // Warm cream (same)
    static let surfaceInputColor: UInt = 0xEDE9E1 // Warm cream darker
    static let accentGoldColor: UInt = 0xC9A96E // Muted warm gold
    static let successColor: UInt = 0x2D5A3D // Same as primary
    static let gradientStartColor: UInt = 0x3D7A52 // Lighter forest green
    static let gradientEndColor: UInt = 0x2D5A3D // Deep forest green
}
