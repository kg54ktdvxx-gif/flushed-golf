// MARK: - GroundTruthFile.swift

// Decodable view of `TestVideos/GroundTruth/*_clubhead_gt.json` (written by
// MLTraining/Scripts/review_labels.py --clubhead-gt). Only the fields the CLI needs.

import Foundation

struct ClubHeadGroundTruth: Decodable {
    struct Annotation: Decodable {
        let frameIndex: Int
        let x: Double
        let y: Double
        let isVisible: Bool?
    }

    let videoFileName: String?
    let totalFrames: Int?
    let frameRate: Double?
    let width: Int?
    let height: Int?
    /// Phase name (SwingPhase camelCase, e.g. "address", "top", "impact", "finish") → first frame.
    let phaseTransitions: [String: Int]?
    let annotations: [Annotation]?

    /// Phase windows from the annotated transitions, when address/top/impact are all present.
    /// `finish` falls back to `lastFrame`.
    func phaseWindows(lastFrame: Int) -> PhaseWindows? {
        guard let transitions = phaseTransitions,
              let top = transitions["top"],
              let impact = transitions["impact"] else {
            return nil
        }
        let address = transitions["address"] ?? 0
        let finish = transitions["finish"] ?? lastFrame
        guard address <= top, top < impact, impact <= finish else { return nil }
        return PhaseWindows(addressStart: address, topStart: top, impactStart: impact, end: finish, source: .groundTruth)
    }
}

func loadGroundTruth(at path: String) throws -> ClubHeadGroundTruth {
    let url = URL(fileURLWithPath: path).standardizedFileURL
    let data = try Data(contentsOf: url)
    return try JSONDecoder().decode(ClubHeadGroundTruth.self, from: data)
}
