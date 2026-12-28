// MARK: - DesignSystemTests.swift

// FlushedGolf - The redesign's one system, checked (redesign R4, 19 Nov 2026): every symbol is
// real, every text colour can be read on every surface, and the redesigned screens bring no
// styles of their own.

@testable import FlushedGolf
import UIKit
import FlushedGolfCore
import XCTest

final class DesignSystemTests: XCTestCase {
    // MARK: Symbols

    func testEverySymbolIsARealSystemSymbol() {
        for symbol in Design.Symbol.allCases {
            XCTAssertNotNil(UIImage(systemName: symbol.systemName), "\(symbol): \"\(symbol.systemName)\" is not a system symbol")
        }
    }

    // MARK: The one green

    /// The app's global accent, which the system uses where no tint is set (an alert's main
    /// button, a text cursor), is the design system's accent. It was empty until 19 Nov 2026, so
    /// those were the system's blue.
    func testTheAppsAccentColourIsTheDesignSystemsAccent() throws {
        let accent = try XCTUnwrap(UIColor(named: "AccentColor"), "the asset catalog has an AccentColor")
        var red: CGFloat = 0, green: CGFloat = 0, blue: CGFloat = 0, alpha: CGFloat = 0
        XCTAssertTrue(accent.getRed(&red, green: &green, blue: &blue, alpha: &alpha))
        let hex = (UInt((red * 255).rounded()) << 16) | (UInt((green * 255).rounded()) << 8) | UInt((blue * 255).rounded())
        XCTAssertEqual(hex, Design.Hex.accent, "AccentColor is #\(String(hex, radix: 16)), the design system's accent is #\(String(Design.Hex.accent, radix: 16))")
    }

    // MARK: Contrast

    /// WCAG relative luminance of an sRGB colour
    private func luminance(_ hex: UInt) -> Double {
        func channel(_ shift: UInt) -> Double {
            let value = Double((hex >> shift) & 0xFF) / 255
            return value <= 0.03928 ? value / 12.92 : pow((value + 0.055) / 1.055, 2.4)
        }
        return 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
    }

    private func contrast(_ a: UInt, _ b: UInt) -> Double {
        let (light, dark) = (max(luminance(a), luminance(b)), min(luminance(a), luminance(b)))
        return (light + 0.05) / (dark + 0.05)
    }

    func testTextCanBeReadOnEverySurface() {
        let surfaces = [("ground", Design.Hex.ground), ("surface", Design.Hex.surface), ("raised", Design.Hex.raised), ("on surface", Design.Hex.onSurface)]
        let texts = [
            ("text", Design.Hex.text), ("second text", Design.Hex.secondText), ("accent", Design.Hex.accent),
            ("top", Design.Hex.top), ("impact", Design.Hex.impact), ("danger", Design.Hex.danger),
        ]
        for (textName, text) in texts {
            for (surfaceName, surface) in surfaces {
                XCTAssertGreaterThanOrEqual(contrast(text, surface), 4.5, "\(textName) on \(surfaceName)")
            }
        }
    }

    /// Outdoors the picture behind a chip can be white: the dark layer alone must carry the words
    /// (25 Dec 2026: the filming checks read about 2.4:1 against a pale sky)
    func testWordsOnGlassCanBeReadOverAWhiteSky() {
        let grey = UInt(((1 - Design.Palette.wordsDimAlpha) * 255).rounded())
        XCTAssertGreaterThanOrEqual(contrast(Design.Hex.text, grey << 16 | grey << 8 | grey), 4.5)
    }

    func testButtonLabelsCanBeReadOnTheirFills() {
        XCTAssertGreaterThanOrEqual(contrast(Design.Hex.ground, Design.Hex.accent), 4.5, "the green button's label")
        XCTAssertGreaterThanOrEqual(contrast(Design.Hex.ground, Design.Hex.text), 4.5, "the Play button's symbol")
    }

    // MARK: No styles of their own

    /// What is already rebuilt on the design system: a folder, or a file where its folder still
    /// holds screens that aren't (the library's recovery row in Features/Swings, the TV's screen
    /// in Features/Practice). Added to as each screen is rebuilt.
    static let redesigned = [
        "Features/Review", "Features/Onboarding", "Features/Compare", "Features/Progress", "Features/Settings/SettingsSheet.swift", "Features/Settings/LegalViews.swift",
        "Features/Swings/SwingsView.swift", "Features/Swings/SwingTiles.swift", "Features/Swings/SwingSessions.swift",
        "Features/Swings/ImportViews.swift", "Features/Swings/SwingImporter.swift", "Shared/Navigation/HomeBar.swift",
        "Features/Practice/PracticeView.swift", "Features/Practice/PracticeReplayOverlay.swift", "Features/Practice/SetupGuideView.swift",
        "Features/Tempo/TempoTrainerView.swift",
    ]

    /// What a redesigned screen may not write for itself, and what it should use instead
    static let rules: [(name: String, pattern: String)] = [
        ("a font size of its own (use Design.TextStyle or a system text style)", #"\.font\(\.(system|custom)\("#),
        ("a colour of its own (use Design.Palette)", #"Color\((hex|red|white|\.sRGB)"#),
        ("plain white or black (use Design.Palette)", #"(?<![A-Za-z0-9_])\.(white|black)(?![A-Za-z0-9_])"#),
        ("the old colour tokens (use Design.Palette)", #"AppColors\."#),
        ("a system symbol by name (use Design.Symbol)", #"system(Name|Image): ""#),
        ("a corner radius of its own (use Design.Radius)", #"cornerRadius: [0-9]"#),
        ("a button shape of its own (use a control from Shared/Design)", #"in: (Capsule|Circle)\(\)"#),
    ]

    static func broken(_ line: String) -> [String] {
        guard !line.trimmingCharacters(in: .whitespaces).hasPrefix("//") else { return [] }
        return rules.filter { line.range(of: $0.pattern, options: .regularExpression) != nil }.map(\.name)
    }

    func testRedesignedScreensBringNoStylesOfTheirOwn() throws {
        let app = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("FlushedGolfApp")
        try XCTSkipUnless(FileManager.default.fileExists(atPath: app.path), "the source is only there on the Mac that built this")

        var found: [String] = []
        for folder in Self.redesigned {
            let place = app.appendingPathComponent(folder)
            let files = place.pathExtension == "swift"
                ? (FileManager.default.fileExists(atPath: place.path) ? [place] : [])
                : (FileManager.default.enumerator(at: place, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? [])
                    .filter { $0.pathExtension == "swift" }
            XCTAssertFalse(files.isEmpty, "\(folder) has no Swift files: was it moved?")
            for file in files {
                let lines = try String(contentsOf: file, encoding: .utf8).components(separatedBy: .newlines)
                for (index, line) in lines.enumerated() {
                    for rule in Self.broken(line) {
                        let name = place.pathExtension == "swift" ? folder : "\(folder)/\(file.lastPathComponent)"
                        found.append("\(name):\(index + 1): \(rule)")
                    }
                }
            }
        }
        XCTAssertTrue(found.isEmpty, "One-off styles in redesigned screens:\n" + found.joined(separator: "\n"))
    }

    // MARK: Tempo Trainer's words

    /// The speed sheet gives each speed's swing time for the chosen club, names the tour average,
    /// and says the ratio the club keeps (short shots are 2:1, not 3:1)
    func testTheTempoTrainersSpeedsAreDescribedForTheChosenClub() throws {
        let full = try XCTUnwrap(TempoPreset.defaultPresets.first { $0.ratio == 3 })
        XCTAssertEqual(TempoText.speedDetail(.standard, preset: full), "0.93 s, the tour average")
        XCTAssertEqual(TempoText.speedDetail(.slow, preset: full), "1.20 s")
        XCTAssertEqual(TempoText.speedNote(full), "Every speed is 3:1. Slower ones give you longer to make the swing.")
        if let short = TempoPreset.defaultPresets.first(where: { $0.ratio == 2 }) {
            XCTAssertTrue(TempoText.speedNote(short).hasPrefix("Every speed is 2:1."))
            XCTAssertFalse(TempoText.speedDetail(.standard, preset: short).contains("tour average"))
        }
        XCTAssertEqual(TempoText.beat(.none), "Ready")
        XCTAssertEqual(TempoText.beat(.impact), "Hit")
        XCTAssertEqual(TempoText.seconds(3), "3 s")
    }

    /// The check itself: each kind of one-off is caught, and the system's own way is not
    func testTheCheckCatchesEachKindOfOneOff() {
        let oneOffs = [
            #".font(.system(size: 13, weight: .bold))"#, #".foregroundStyle(Color(hex: 0x123456))"#, #".background(.white)"#,
            #".foregroundStyle(AppColors.Studio.accent)"#, #"Image(systemName: "xmark")"#, #"Label("Film", systemImage: "video")"#,
            #"RoundedRectangle(cornerRadius: 9)"#, #".background(Design.Palette.accent, in: Capsule())"#,
        ]
        for line in oneOffs {
            XCTAssertFalse(Self.broken(line).isEmpty, "not caught: \(line)")
        }
        let fine = [
            #".font(Design.TextStyle.note)"#, #".font(.title3)"#, #"Image(symbol: .close)"#, #".foregroundStyle(Design.Palette.text)"#,
            #"RoundedRectangle(cornerRadius: Design.Radius.card, style: .continuous)"#, #"// .background(.white) in a comment"#,
            #".accessibilityLabel("Show the whole clip")"#,
        ]
        for line in fine {
            XCTAssertTrue(Self.broken(line).isEmpty, "wrongly caught: \(line) → \(Self.broken(line))")
        }
    }
}
