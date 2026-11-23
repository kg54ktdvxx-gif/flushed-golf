import CoreGraphics
import XCTest

@testable import FlushedGolfCore

/// Phase labels from the found swing (`SwingAnalysisPipeline.phasesFromSwing`): in swing order
/// on every frame, with the swing's own moments as the key frames.
final class PhasesFromSwingTests: XCTestCase {
    private func swing(takeaway: Int, top: Int, impact: Int, frameRate: Double) -> SwingFinder.Swing {
        func moment(_ frame: Int) -> SwingFinder.Moment { .init(frameIndex: frame, time: Double(frame) / frameRate) }
        return SwingFinder.Swing(
            address: CGPoint(x: 0.5, y: 0.55), takeaway: moment(takeaway), top: moment(top), impact: moment(impact),
            peakImageSpeed: 6
        )
    }

    private func detections(_ frames: StrideThrough<Int>, frameRate: Double) -> [SwingPhaseDetection] {
        frames.map {
            SwingPhaseDetection(frameIndex: $0, timestamp: Double($0) / frameRate, phase: .background,
                                confidence: 0.3, boundingBox: nil, allConfidences: [:])
        }
    }

    /// The owner's 15 Nov 2026 face-on driver as the finder found it, at production sampling
    func testFifteenNovemberPhasesAreInSwingOrder() {
        let phases = SwingAnalysisPipeline.phasesFromSwing(
            swing(takeaway: 533, top: 768, impact: 838, frameRate: 240),
            detections: detections(stride(from: 0, through: 1320, by: 8), frameRate: 240),
            frameRate: 240
        ).map(\.phase)
        XCTAssertEqual(phases, phases.sorted { $0.rawValue < $1.rawValue })
        XCTAssertEqual(Set(phases), Set(SwingPhase.allCases.filter { $0 != .background }))
    }

    func testKeyFramesAreTheSwingsOwnMoments() {
        let phases = SwingAnalysisPipeline.phasesFromSwing(
            swing(takeaway: 533, top: 768, impact: 838, frameRate: 240),
            detections: detections(stride(from: 0, through: 1320, by: 8), frameRate: 240),
            frameRate: 240
        )
        func key(_ phase: SwingPhase) -> [Int] { phases.filter { $0.phase == phase && $0.confidence == 1.0 }.map(\.frameIndex) }
        XCTAssertEqual(key(.address), [528]) // nearest processed frame to 533 at or before the takeaway
        XCTAssertEqual(key(.top), [768])
        XCTAssertEqual(key(.impact), [840]) // 838 lies between processed frames 832 and 840
        XCTAssertEqual(key(.finish), [984]) // impact + 0.6 s = 982
        XCTAssertTrue(phases.filter { ![.address, .top, .impact, .finish].contains($0.phase) }.allSatisfy { $0.confidence == 0.8 })
    }

    /// A downswing shorter than two ±50 ms windows: top and impact meet halfway instead of overlapping
    func testShortDownswingKeepsOrder() {
        let phases = SwingAnalysisPipeline.phasesFromSwing(
            swing(takeaway: 100, top: 300, impact: 315, frameRate: 240),
            detections: detections(stride(from: 0, through: 600, by: 1), frameRate: 240),
            frameRate: 240
        ).map(\.phase)
        XCTAssertEqual(phases, phases.sorted { $0.rawValue < $1.rawValue })
        XCTAssertEqual(phases[300], .top)
        XCTAssertEqual(phases[315], .impact)
    }

    /// A clip below slow motion (24 fps): still every phase, in order
    func testLowFrameRateKeepsOrder() {
        let phases = SwingAnalysisPipeline.phasesFromSwing(
            swing(takeaway: 31, top: 53, impact: 60, frameRate: 24),
            detections: detections(stride(from: 0, through: 85, by: 1), frameRate: 24),
            frameRate: 24
        ).map(\.phase)
        XCTAssertEqual(phases, phases.sorted { $0.rawValue < $1.rawValue })
        XCTAssertEqual(phases[53], .top)
        XCTAssertEqual(phases[60], .impact)
    }
}
