// MARK: - SwingAnalysisResultCodableTests.swift

// FlushedGolf - Golf Swing Analysis Platform
// Copyright (c) 2026 Flushed Golf. All rights reserved.
//
// Cache compatibility for SwingAnalysisResult: the on-disk JSON written by earlier
// builds must keep decoding, and the current build must write the current keys.

import CoreGraphics
import CoreMedia
@testable import FlushedGolfCore
import Foundation
import Testing

@Suite("SwingAnalysisResult Codable")
struct SwingAnalysisResultCodableTests {
    private func frame(_ index: Int, club: ClubDetection? = nil) -> FrameData {
        FrameData(
            frameIndex: index,
            timestamp: Double(index) / 60,
            presentationTime: CMTime(value: CMTimeValue(index * 10), timescale: 600),
            pixelBuffer: nil,
            frameRate: 60,
            club: club
        )
    }

    @Test("Raw club observations round-trip with confidence and source, under the new key only")
    func rawObservationsRoundTrip() throws {
        let observations: [Int: RawClubObservation] = [
            3: RawClubObservation(position: CGPoint(x: 0.4, y: 0.6), timestamp: 0.05, confidence: 0.83, source: .yolo),
            4: RawClubObservation(position: CGPoint(x: 0.42, y: 0.58), timestamp: 0.0667, confidence: 0.31, source: .visionTracker),
        ]
        let result = SwingAnalysisResult(frames: [3: frame(3), 4: frame(4)], rawClubObservations: observations)

        let data = try JSONEncoder().encode(result)
        let json = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        #expect(json["rawClubObservations"] != nil)
        #expect(json["rawClubPositions"] == nil, "positions-only key is legacy and must not be written")

        let decoded = try JSONDecoder().decode(SwingAnalysisResult.self, from: data)
        #expect(decoded.rawClubObservations == observations)
        #expect(decoded.rawClubPositions == observations.mapValues(\.position))
    }

    @Test("Legacy caches with rawClubPositions decode to observations without confidence or source")
    func legacyRawPositionsDecode() throws {
        var legacy = try #require(try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(SwingAnalysisResult(frames: [1: frame(1)]))
        ) as? [String: Any])
        // CGPoint encodes as [x, y]
        legacy["rawClubPositions"] = ["7": [0.25, 0.75], "9": [0.3, 0.7]]
        let data = try JSONSerialization.data(withJSONObject: legacy)

        let decoded = try JSONDecoder().decode(SwingAnalysisResult.self, from: data)
        let observations = try #require(decoded.rawClubObservations)
        #expect(observations.count == 2)
        #expect(observations[7]?.position == CGPoint(x: 0.25, y: 0.75))
        #expect(observations[9]?.position == CGPoint(x: 0.3, y: 0.7))
        #expect(observations.values.allSatisfy { $0.confidence == nil && $0.source == nil && $0.timestamp == nil })
        #expect(decoded.rawClubPositions?[7] == CGPoint(x: 0.25, y: 0.75))
    }

    @Test("Legacy frames carrying a poseAnchor key still decode")
    func legacyPoseAnchorIgnored() throws {
        var json = try #require(try JSONSerialization.jsonObject(
            with: JSONEncoder().encode(SwingAnalysisResult(frames: [2: frame(2)]))
        ) as? [String: Any])
        var frames = try #require(json["frames"] as? [String: Any])
        var frame2 = try #require(frames["2"] as? [String: Any])
        frame2["poseAnchor"] = ["position": [0.5, 0.5], "sigma": 0.1, "confidence": 0.9]
        frames["2"] = frame2
        json["frames"] = frames

        let decoded = try JSONDecoder().decode(SwingAnalysisResult.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(decoded.frames[2]?.frameIndex == 2)
    }
}
