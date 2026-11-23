import CoreGraphics
@testable import FlushedGolfCore
import Foundation
import XCTest

// MARK: - RestingClubTests

/// Which of the detector's proposals is the club while it rests before the swing (`RestingClub`).
///
/// The made-up frames are a golfer from behind at 120 frames a second: the club head resting at
/// the right, the hands up and to the left of it, the club 0.27 of the picture's height long.
final class RestingClubTests: XCTestCase {
    private let aspect: CGFloat = 9.0 / 16.0
    private let address = CGPoint(x: 0.8, y: 0.75)
    private let handsAtAddress = CGPoint(x: 0.6, y: 0.5)
    /// About a club's length from the club: a lamp, a chair leg
    private let somethingElse = CGPoint(x: 0.5, y: 0.6)

    private func swing(takeaway: Int = 40, top: Int = 240, hands: CGPoint? = CGPoint(x: 0.6, y: 0.5)) -> SwingFinder.Swing {
        SwingFinder.Swing(
            address: address,
            takeaway: .init(frameIndex: takeaway, time: Double(takeaway) / 120),
            top: .init(frameIndex: top, time: Double(top) / 120),
            impact: .init(frameIndex: top + 40, time: Double(top + 40) / 120),
            peakImageSpeed: 5,
            addressHands: hands
        )
    }

    /// 200 frames: the club at rest until frame 90, then going back, 0.0046 of the picture's
    /// height a frame, so that it is off its resting place by frame 96 and half its length away
    /// by frame 120. The hands stay where they were throughout, as they nearly do on real swings.
    private func frames(_ change: (Int, inout RestingClub.Frame) -> Void = { _, _ in }) -> [RestingClub.Frame] {
        (0 ..< 200).map { index in
            let gone = CGFloat(max(0, index - 90)) * 0.004
            var frame = RestingClub.Frame(
                index: index, time: Double(index) / 120, head: CGPoint(x: address.x - gone, y: address.y - gone), hands: handsAtAddress
            )
            change(index, &frame)
            return frame
        }
    }

    private func settle(_ frames: [RestingClub.Frame], swing: SwingFinder.Swing? = nil, until: TimeInterval = 1.6) -> RestingClub.Settled {
        RestingClub.settle(frames, swing: swing ?? self.swing(), aspect: aspect, until: until)
    }

    // MARK: - The indoor swing's pattern

    /// The detector's most confident "club" on something else for thirty frames as the swing
    /// begins, with a proposal on the club itself on the first ten and the last ten
    func testAMarkElsewhereWhileTheClubIsStillSeenAtRestIsNotTheClub() {
        let stored = frames { index, frame in
            guard (40 ..< 70).contains(index) else { return }
            frame.head = self.somethingElse
            if !(50 ..< 60).contains(index) { frame.others = [self.address] }
        }
        let settled = settle(stored)
        XCTAssertEqual(Set(settled.taken.keys), Set(40 ..< 50).union(60 ..< 70), "the proposal on the club is the club")
        XCTAssertTrue(settled.taken.values.allSatisfy { $0 == 0 })
        XCTAssertEqual(settled.rejected, Set(50 ..< 60), "with no proposal on the club, the frame has no club head")
        XCTAssertFalse(settled.isEmpty)
    }

    func testTheProposalNearestTheRestingPlaceIsTheOneTaken() {
        let stored = frames { index, frame in
            guard (40 ..< 50).contains(index) else { return }
            frame.head = self.somethingElse
            frame.others = [CGPoint(x: 0.3, y: 0.3), CGPoint(x: self.address.x + 0.004, y: self.address.y), CGPoint(x: self.address.x + 0.02, y: self.address.y)]
        }
        XCTAssertEqual(settle(stored).taken, Dictionary(uniqueKeysWithValues: (40 ..< 50).map { ($0, 1) }))
    }

    // MARK: - What it must leave alone

    /// On the analysed swings the hands had moved a median 0.09 club lengths when the head was
    /// already half a club's length from the ball: a rule from the hands alone would drop these
    func testARealTakeawayIsLeftAloneThoughTheHandsHaveNotMoved() {
        let settled = settle(frames())
        XCTAssertTrue(settled.isEmpty, "\(settled)")
    }

    /// One or two frames with a proposal by the ball, later in the backswing, are a look-alike
    func testALookAlikeByTheBallForAFrameOrTwoChangesNothing() {
        let stored = frames { index, frame in
            if index == 140 || index == 141 { frame.others = [self.address] }
        }
        XCTAssertTrue(settle(stored).isEmpty)
    }

    /// For longer it would pass for the club, were the hands not well away from address by then
    func testALookAlikeByTheBallWithTheHandsGoneFromAddressChangesNothing() {
        let stored = frames { index, frame in
            guard index >= 140 else { return }
            frame.hands = CGPoint(x: self.handsAtAddress.x - 0.1, y: self.handsAtAddress.y - 0.05)
            if (150 ..< 170).contains(index) { frame.others = [self.address] }
        }
        XCTAssertTrue(settle(stored).isEmpty)
    }

    func testFramesFromTheMotionStagesLookOnAreLeftAlone() {
        let stored = frames { index, frame in
            guard (40 ..< 70).contains(index) else { return }
            frame.head = self.somethingElse
            frame.others = [self.address]
        }
        // The motion stage's look begins at frame 60 here
        let settled = settle(stored, until: 0.5)
        XCTAssertEqual(Set(settled.taken.keys), Set(40 ..< 60))
        XCTAssertTrue(settled.rejected.isEmpty)
    }

    func testNothingIsSettledWithoutTheHandsAtAddress() {
        let stored = frames { index, frame in
            if (40 ..< 70).contains(index) { frame.head = self.somethingElse; frame.others = [self.address] }
        }
        XCTAssertTrue(settle(stored, swing: swing(hands: nil)).isEmpty)
        // Nor from frames the pose found no hands on: the club cannot be called at rest there
        let noHands = stored.map { frame -> RestingClub.Frame in
            var frame = frame
            frame.hands = nil
            return frame
        }
        XCTAssertTrue(settle(noHands).isEmpty)
    }

    /// Frames before the stretch the resting place was read from are not looked at
    func testOnlyTheLastThirdOfASecondBeforeTheTakeawayIsLookedAt() {
        let stored = frames { index, frame in
            if index < 4 { frame.head = self.somethingElse }
        }
        XCTAssertTrue(settle(stored).isEmpty, "the takeaway is at frame 40: the look begins at frame 4")
    }

    // MARK: - A waggle

    /// Half a club's length out and back before the club rests again: its marks are left out,
    /// and the takeaway, the last still moment, comes after them
    func testAWagglesMarksAreLeftOutWhenTheClubRestsAgain() {
        let stored = frames { index, frame in
            guard (40 ..< 70).contains(index) else { return }
            // Out to 0.2 of the picture's height from the ball at frame 55, and back
            let out = 0.2 * (1 - abs(CGFloat(index - 55)) / 15)
            frame.head = CGPoint(x: self.address.x - out, y: self.address.y - out * 0.5)
        }
        let settled = settle(stored)
        XCTAssertTrue(settled.taken.isEmpty)
        XCTAssertFalse(settled.rejected.isEmpty)
        XCTAssertTrue(settled.rejected.isSubset(of: Set(40 ..< 70)))
        // Only its far part: the club's length here is 0.27, half of it 0.14
        XCTAssertFalse(settled.rejected.contains(41))
        XCTAssertTrue(settled.rejected.contains(55))
    }

    // MARK: - The analysed swings

    /// What the swing finder and the path stage were given for one clip, and what the run found
    private struct Kept {
        let name: String
        let inputs: ClubTrailInputs
        let aspect: CGFloat
        /// "takeaway f82, top f226, impact f270", as the run that kept the inputs reported it
        let reported: (takeaway: Int, top: Int)?
    }

    private static func keptRuns() throws -> [Kept] {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // Every analysed clip through the pipeline as it stood on the morning of 23 Nov 2026
        // (`TestResults/seen-path-2026-11-23/dump_inputs.sh`): kept outside git
        let root = repository.appendingPathComponent("TestResults/seen-path-2026-11-23/inputs")
        let files = ["range17", "range20", "twocamera15", "home22"].flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: root.appendingPathComponent(folder), includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.pathExtension == "trailinputs" }
        }
        try XCTSkipUnless(files.count >= 80, "The analysed swings' inputs are not on this Mac (they are kept outside git)")
        return try files.sorted { $0.path < $1.path }.map { file in
            let name = file.deletingPathExtension().lastPathComponent
            let report = (try? String(contentsOf: file.deletingPathExtension().appendingPathExtension("txt"), encoding: .utf8)) ?? ""
            let shown = report.firstMatch(of: /(\d+)x(\d+) display/)
            let aspect: CGFloat = shown.flatMap { match in
                guard let width = Double(match.1), let height = Double(match.2), height > 0 else { return nil }
                return CGFloat(width / height)
            } ?? 9.0 / 16.0
            let found = report.firstMatch(of: /takeaway f(\d+), top f(\d+), impact f\d+/)
            return Kept(
                name: name,
                inputs: try JSONDecoder().decode(ClubTrailInputs.self, from: Data(contentsOf: file)),
                aspect: aspect,
                reported: found.flatMap { match in Int(match.1).flatMap { takeaway in Int(match.2).map { (takeaway, $0) } } }
            )
        }
    }

    private static func swing(in observations: [ClubTrailPostProcessor.Observation], of kept: Kept) -> SwingFinder.Swing? {
        SwingFinder().findMainSwing(
            in: SwingFinder.samples(from: observations, minConfidence: kept.inputs.minConfidence, within: kept.inputs.denseWindows),
            aspect: kept.aspect, golferHeight: kept.inputs.golferHeight, hands: kept.inputs.handsPath ?? []
        )
    }

    /// Each frame's club as the detector gave it, from the kept inputs
    private static func frames(of kept: Kept) -> [RestingClub.Frame] {
        let proposals = Dictionary(uniqueKeysWithValues: (kept.inputs.proposalFrames ?? []).map { ($0.frameIndex, $0) })
        return kept.inputs.observations.filter { $0.source == .yolo }.map { observation in
            var wrists: [CGPoint] = []
            if let left = observation.leftWrist, observation.leftWristConfidence >= SwingFinder.minWristConfidence { wrists.append(left) }
            if let right = observation.rightWrist, observation.rightWristConfidence >= SwingFinder.minWristConfidence { wrists.append(right) }
            let others = (proposals[observation.frameIndex]?.proposals ?? [])
                .map(\.position)
                .filter { hypot($0.x - observation.position.x, $0.y - observation.position.y) > 1e-6 }
            return RestingClub.Frame(
                index: observation.frameIndex, time: observation.timestamp, head: observation.position, others: others,
                hands: wrists.isEmpty ? nil : CGPoint(x: wrists.map(\.x).reduce(0, +) / CGFloat(wrists.count), y: wrists.map(\.y).reduce(0, +) / CGFloat(wrists.count))
            )
        }
    }

    /// The observations as the pipeline leaves them after `RestingClub`
    private static func observations(of kept: Kept, after settled: RestingClub.Settled, frames: [RestingClub.Frame]) -> [ClubTrailPostProcessor.Observation] {
        let byIndex = Dictionary(uniqueKeysWithValues: frames.map { ($0.index, $0) })
        return kept.inputs.observations.compactMap { observation in
            if settled.rejected.contains(observation.frameIndex) { return nil }
            guard let which = settled.taken[observation.frameIndex], let frame = byIndex[observation.frameIndex] else { return observation }
            return ClubTrailPostProcessor.Observation(
                frameIndex: observation.frameIndex, timestamp: observation.timestamp, position: frame.others[which],
                confidence: 0.2, source: .yolo, headBox: observation.headBox,
                leftWrist: observation.leftWrist, leftWristConfidence: observation.leftWristConfidence,
                rightWrist: observation.rightWrist, rightWristConfidence: observation.rightWristConfidence,
                seenAtRest: true
            )
        }
    }

    /// One clip's swing is the one found before the motion stage: from what that stage left,
    /// no swing is found, and the pipeline keeps the earlier one. It cannot be played again
    /// from the kept inputs; the whole pipeline run on it is the check (`after.txt` beside them).
    private static let foundBeforeTheMotionStage: Set<String> = ["auto_swing_1795330917.837358"]

    /// The swing finder as it is today finds, from what the run of that morning gave it, the
    /// takeaway and the top that run reported: nothing built on 23 Nov moves a swing whose
    /// start was seen.
    func testTheFinderFindsTheAnalysedSwingsAsItDid() throws {
        var swings = 0
        for kept in try Self.keptRuns() {
            let found = Self.swing(in: kept.inputs.observations, of: kept)
            guard let reported = kept.reported, !Self.foundBeforeTheMotionStage.contains(kept.name) else {
                XCTAssertNil(found, "\(kept.name): no swing was found, and one is now")
                continue
            }
            swings += 1
            XCTAssertEqual(found?.takeaway.frameIndex, reported.takeaway, "\(kept.name): takeaway")
            XCTAssertEqual(found?.top.frameIndex, reported.top, "\(kept.name): top")
            XCTAssertEqual(found?.startWasSeen, true, "\(kept.name): the start was seen")
        }
        XCTAssertEqual(swings, 77)
    }

    /// Of the 77 swings that can be played again, one has marks before the swing that are not
    /// the club: the swing filmed indoors that the rule was made for, looked at on frames
    /// (`TestResults/seen-path-2026-11-23/takeaway951`). On the other 76 nothing is touched.
    func testOnlyTheIndoorSwingHasMarksAtRestThatAreNotTheClub() throws {
        var settledOn: [String] = []
        for kept in try Self.keptRuns() {
            guard let swing = Self.swing(in: kept.inputs.observations, of: kept) else { continue }
            let frames = Self.frames(of: kept)
            let settled = RestingClub.settle(frames, swing: swing, aspect: kept.aspect, until: swing.top.time - 0.4)
            guard !settled.isEmpty else { continue }
            settledOn.append(kept.name)
            guard kept.name == "auto_swing_1795330951.45781" else { continue }

            // The detector's most confident proposal is off the club from frame 45 to frame 92
            // but for six frames; another proposal is on the club on 21 of the 42
            XCTAssertEqual(settled.taken.keys.sorted(), Array(45 ... 48) + Array(51 ... 54) + [56, 57, 58] + Array(63 ... 67) + Array(88 ... 92))
            XCTAssertEqual(settled.rejected, Set([55] + Array(68 ... 87)))
            // The club is last seen at rest on frame 67 and not seen again until frame 88, when
            // it has left its place: the backswing began somewhere in those 0.18 s
            let again = try XCTUnwrap(Self.swing(in: Self.observations(of: kept, after: settled, frames: frames), of: kept))
            XCTAssertEqual(swing.takeaway.frameIndex, 66, "as it was read from the wrong marks, with a tempo of 3.2:1")
            XCTAssertEqual(again.takeaway.frameIndex, 67)
            XCTAssertEqual(again.startUnseenUntil ?? 0, 0.735, accuracy: 0.005)
            XCTAssertEqual(again.tempoRatio, 0, "no tempo is given")
            XCTAssertEqual(again.top.frameIndex, swing.top.frameIndex)
            XCTAssertEqual(again.impact.frameIndex, swing.impact.frameIndex)
        }
        XCTAssertEqual(settledOn, ["auto_swing_1795330951.45781"])
    }
}
