import CoreGraphics
import XCTest

@testable import FlushedGolfCore

/// Whether the club head stayed in the picture (`ClubInFrame`): on drawn-up paths, which run
/// anywhere, and on the analysed swings kept outside git, which are where its limits come from.
final class ClubInFrameTests: XCTestCase {
    /// A swing's path as an ellipse around the golfer, 400 positions
    private func arc(centre: CGPoint = CGPoint(x: 0.5, y: 0.45), across: CGFloat, up: CGFloat) -> [CGPoint] {
        (0 ..< 400).map { index in
            let angle = CGFloat(index) / 400 * 2 * .pi
            return CGPoint(x: centre.x + across * cos(angle), y: centre.y + up * sin(angle))
        }
    }

    func testAPathWellInsideIsInFrame() {
        XCTAssertEqual(ClubInFrame.judge(arc(across: 0.3, up: 0.25)), .inFrame)
    }

    func testAPathThatRunsAlongAnEdgeLeftOnThatSide() {
        // The head goes out on the right: the path is held at the edge while it is gone
        let path = arc(across: 0.6, up: 0.25).map { CGPoint(x: min($0.x, 1.0), y: $0.y) }
            .map { CGPoint(x: max($0.x, 0.1), y: $0.y) }
        XCTAssertEqual(ClubInFrame.judge(path), .out([.right]))
        XCTAssertFalse(ClubInFrame.judge(path).isOK)
    }

    func testTheSideItSpentLongestAtComesFirst() {
        var path = arc(across: 0.3, up: 0.25)
        path += Array(repeating: CGPoint(x: 0.5, y: 0.01), count: 10)
        path += Array(repeating: CGPoint(x: 0.99, y: 0.5), count: 40)
        XCTAssertEqual(ClubInFrame.judge(path), .out([.right, .top]))
    }

    func testAPathPastTheEdgeCounts() {
        // The analysis can put the head a little outside the picture (−0.002 on a 15 Nov swing)
        var path = arc(across: 0.3, up: 0.25)
        path += Array(repeating: CGPoint(x: -0.002, y: 0.44), count: 12)
        XCTAssertEqual(ClubInFrame.judge(path), .out([.left]))
    }

    func testOneStrayFrameAtTheEdgeIsNotALeavingClub() {
        var path = arc(across: 0.3, up: 0.25)
        path += Array(repeating: CGPoint(x: 0.995, y: 0.5), count: ClubInFrame.fewestFrames - 1)
        XCTAssertEqual(ClubInFrame.judge(path), .inFrame)
    }

    func testAPathCloseToAnEdgeIsOnlyJust() {
        // The top of the arc comes to 5% from the top of the picture
        let verdict = ClubInFrame.judge(arc(across: 0.3, up: 0.40))
        XCTAssertEqual(verdict, .onlyJust(.top))
        XCTAssertTrue(verdict.isOK)
    }

    func testTooLittleOfAPathIsNoClub() {
        XCTAssertEqual(ClubInFrame.judge([CGPoint]()), .noClub)
        XCTAssertEqual(ClubInFrame.judge([ClubInFrame.Seen]()), .noClub)
        XCTAssertEqual(ClubInFrame.judge(Array(arc(across: 0.3, up: 0.25).prefix(ClubInFrame.fewestPositions - 1))), .noClub)
        XCTAssertEqual(ClubInFrame.judge(Array(repeating: CGPoint(x: CGFloat.nan, y: 0.5), count: 100)), .noClub)
    }

    // MARK: - A club cut off by the edge, and a path that stops near one

    /// The arc with each position's time at 240 frames a second
    private func seen(_ path: [CGPoint], club: (Int, CGPoint) -> CGRect? = { _, _ in nil }) -> [ClubInFrame.Seen] {
        path.enumerated().map { index, point in
            ClubInFrame.Seen(position: point, time: Double(index) / 240, club: club(index, point))
        }
    }

    /// A box round a club whose head is at `head` and whose hands are lower down
    private func box(headAt head: CGPoint, top: CGFloat? = nil) -> CGRect {
        let upper = top ?? head.y - 0.01
        return CGRect(x: head.x - 0.02, y: upper, width: 0.04, height: max(0.02, head.y + 0.2 - upper))
    }

    func testAClubCutOffByTheTopLeftThatWay() {
        // The head mark never comes within a fifth of the picture of the top, but for twenty
        // frames the detector's box round the club runs to the top edge: the head is off the
        // picture and the mark is on the shaft (22 Nov 2026, the owner's first session at home)
        let path = arc(across: 0.3, up: 0.25)
        XCTAssertEqual(ClubInFrame.judge(path), .inFrame)
        let cut = seen(path) { index, head in self.box(headAt: head, top: (280 ..< 300).contains(index) ? 0.012 : nil) }
        XCTAssertEqual(ClubInFrame.judge(cut), .out([.top]))
        XCTAssertFalse(ClubInFrame.judge(cut).isOK)
        // Boxes that end at the head say nothing more than the positions do
        XCTAssertEqual(ClubInFrame.judge(seen(path) { _, head in self.box(headAt: head) }), .inFrame)
        // Three frames of it could be a stray box
        let stray = seen(path) { index, head in self.box(headAt: head, top: (280 ..< 283).contains(index) ? 0.012 : nil) }
        XCTAssertEqual(ClubInFrame.judge(stray), .inFrame)
    }

    func testABoxThatReachesAnEdgeAwayFromTheHeadIsNotACutOffClub() {
        // At address indoors the detector's box took in the golfer too and ran to the picture's
        // left edge, with the head at the other end of it (22 Nov 2026): the club is all there
        let path = arc(across: 0.3, up: 0.25)
        let sloppy = seen(path) { index, head in
            (100 ..< 140).contains(index) ? CGRect(x: 0.005, y: head.y - 0.3, width: head.x + 0.02, height: 0.32) : nil
        }
        XCTAssertEqual(ClubInFrame.judge(sloppy), .inFrame)
        // The same box with the head at its left end is a club cut off on the left
        let cut = seen(path) { index, head in
            (100 ..< 140).contains(index) ? CGRect(x: 0.005, y: head.y - 0.01, width: 2 * head.x, height: 0.3) : nil
        }
        XCTAssertEqual(ClubInFrame.judge(cut), .out([.left]))
    }

    func testAPathThatStopsCloseToAnEdgeHeadingForItLeft() {
        // The head goes out by the top fast: nothing is found while it is gone, and the path's
        // last head before the gap is 4% from the edge and still climbing
        let whole = arc(across: 0.3, up: 0.45)
        let inside = seen(whole).filter { $0.position.y >= 0.04 }
        XCTAssertLessThan(inside.count, whole.count - 40)
        XCTAssertEqual(ClubInFrame.judge(inside), .out([.top]))
        // From the positions alone it only just stayed in: the rule broken on purpose
        XCTAssertEqual(ClubInFrame.judge(inside.map(\.position)), .onlyJust(.top))
        // With the gap filled in, the filled-in frames are not heads that were found: the same
        XCTAssertEqual(ClubInFrame.judge(seen(whole).map { one in
            var one = one
            if one.position.y < 0.04 { one.position.y = 0.04; one.measured = false }
            return one
        }), .out([.top]))
    }

    func testAGapWellInsideThePictureIsNotALeavingClub() {
        // The head hidden behind the golfer for a while, in the middle of the picture
        let path = seen(arc(across: 0.3, up: 0.25))
        let hidden = path.enumerated().filter { !(150 ..< 230).contains($0.offset) }.map(\.element)
        XCTAssertEqual(ClubInFrame.judge(hidden), .inFrame)
    }

    func testAPathThatStopsCloseToAnEdgeGoingAlongItStayedIn() {
        // Close to the top and moving across, not up: lost for a while, found again further along
        var path: [ClubInFrame.Seen] = []
        for index in 0 ..< 200 {
            path.append(.init(position: CGPoint(x: 0.2 + 0.001 * CGFloat(index), y: 0.3), time: Double(index) / 240))
        }
        for index in 200 ..< 260 {
            path.append(.init(position: CGPoint(x: 0.2 + 0.001 * CGFloat(index), y: 0.06), time: Double(index) / 240))
        }
        for index in 320 ..< 400 {
            path.append(.init(position: CGPoint(x: 0.2 + 0.001 * CGFloat(index), y: 0.06), time: Double(index) / 240))
        }
        XCTAssertEqual(ClubInFrame.judge(path), .onlyJust(.top))
    }

    // MARK: - The analysed swings

    private struct Trajectory: Decodable {
        struct Point: Decodable {
            let frameIndex: Int
            let x: CGFloat
            let y: CGFloat
            let time: Double?
            let source: String?
            let club: [CGFloat]?
        }

        let points: [Point]

        var seen: [ClubInFrame.Seen] {
            points.map { point in
                ClubInFrame.Seen(
                    position: CGPoint(x: point.x, y: point.y),
                    time: point.time ?? Double(point.frameIndex) / 240,
                    measured: point.source == nil || point.source == "yolo" || point.source == "motion",
                    club: point.source == "yolo" ? point.club.flatMap { $0.count == 4 ? CGRect(x: $0[0], y: $0[1], width: $0[2], height: $0[3]) : nil } : nil
                )
            }
        }
    }

    /// The swings whose club head is at or past the picture's edge in the video, and the side it
    /// left by. Five were found on 21 Nov 2026 (looked at frame by frame). The seven filmed at
    /// home on 22 Nov 2026 all leave by the top in the backswing; in the first and the last of
    /// them the path never reaches the edge, and only the detector's box round the club shows it.
    private static let left: [String: ClubInFrame.Side] = [
        "IMG_0218_swing12": .right,
        "IMG_0218_swing13": .right,
        "IMG_0218_swing14": .right,
        "P2_S13_faceon": .left,
        "P4_S05_dtl": .left,
        "auto_swing_1795330774.966401": .top,
        "auto_swing_1795330784.615839": .top,
        "auto_swing_1795330810.378648": .top,
        "auto_swing_1795330841.438665": .top,
        "auto_swing_1795330917.837358": .top,
        "auto_swing_1795330951.45781": .top,
        "auto_swing_1795330984.091434": .top
    ]

    func testTheAnalysedSwings() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        // Each swing's path as the pipeline makes it today, with the time, the source and the
        // detector's box on every frame (`TestResults/audit-2026-11-22/run_inframe.sh`)
        let folders = ["range17", "range20", "twocamera15", "home22"]
            .map { repository.appendingPathComponent("TestResults/club-in-frame-2026-11-22/\($0)") }
        let files = folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasSuffix("_trajectory.json") }
        }
        try XCTSkipUnless(files.count >= 80, "The analysed swings are not on this Mac (they are kept outside git)")

        var seenLeaving: Set<String> = []
        for file in files {
            let name = file.lastPathComponent.replacingOccurrences(of: "_trajectory.json", with: "")
            let trajectory = try JSONDecoder().decode(Trajectory.self, from: Data(contentsOf: file))
            let verdict = ClubInFrame.judge(trajectory.seen)
            if let side = Self.left[name] {
                guard case let .out(sides) = verdict else {
                    XCTFail("\(name): the club left on the \(side.rawValue), but the check says \(verdict)")
                    continue
                }
                XCTAssertTrue(sides.contains(side), "\(name): left by \(sides.map(\.rawValue)), not the \(side.rawValue)")
                seenLeaving.insert(name)
            } else {
                XCTAssertTrue(verdict.isOK, "\(name): the club stayed in, but the check says \(verdict)")
            }
        }
        XCTAssertEqual(seenLeaving, Set(Self.left.keys))
    }

    // MARK: - While the swing itself was made

    /// A club as the analysis stores it: its head, and for the detector's own the box round it
    private func club(
        _ index: Int, head: CGPoint, source: ClubDetectionSource = .yolo, box: CGRect? = nil, rate: Double = 120
    ) -> ClubDetection {
        var components = [ClubComponent(type: .clubHead, boundingBox: CGRect(x: head.x - 0.01, y: head.y - 0.01, width: 0.02, height: 0.02), mask: nil, confidence: 0.7)]
        if let box { components.append(ClubComponent(type: .whole, boundingBox: box, mask: nil, confidence: 0.7)) }
        return ClubDetection(frameIndex: index, timestamp: Double(index) / rate, components: components, source: source)
    }

    private func swing(takeaway: Int, impact: Int, rate: Double = 120) -> SwingFinder.Swing {
        SwingFinder.Swing(
            address: CGPoint(x: 0.8, y: 0.75),
            takeaway: .init(frameIndex: takeaway, time: Double(takeaway) / rate),
            top: .init(frameIndex: (takeaway + impact) / 2, time: Double(takeaway + impact) / 2 / rate),
            impact: .init(frameIndex: impact, time: Double(impact) / rate),
            peakImageSpeed: 5,
            addressHands: CGPoint(x: 0.5, y: 0.5)
        )
    }

    /// 240 frames of a club well inside the picture. On `cutOff`, the detector's box runs to the
    /// top edge with its head mark below it: the club is cut off there (the owner's indoor swings).
    private func clubs(cutOff: Range<Int>) -> [ClubDetection] {
        (0 ..< 240).map { index in
            // The head mark in the upper half of the box: it is the club's far end that goes out
            let head = CGPoint(x: 0.3 + 0.001 * Double(index), y: 0.2)
            let box = cutOff.contains(index) ? CGRect(x: 0.2, y: 0.0, width: 0.4, height: 0.5) : CGRect(x: 0.25, y: 0.1, width: 0.3, height: 0.4)
            return club(index, head: head, box: box)
        }
    }

    func testAStoredClubIsReadWithItsBoxOnlyWhereTheHeadIsTheDetectorsOwn() throws {
        let box = CGRect(x: 0.2, y: 0.0, width: 0.4, height: 0.5)
        let detectors = try XCTUnwrap(ClubInFrame.Seen(club(12, head: CGPoint(x: 0.3, y: 0.3), box: box)))
        XCTAssertEqual(detectors.club, box)
        XCTAssertTrue(detectors.measured)
        XCTAssertEqual(detectors.time, 0.1, accuracy: 1e-9)
        XCTAssertEqual(detectors.position.x, 0.3, accuracy: 1e-9)

        let fromMovement = try XCTUnwrap(ClubInFrame.Seen(club(12, head: CGPoint(x: 0.3, y: 0.3), source: .motion, box: box)))
        XCTAssertNil(fromMovement.club, "a head found from the picture's change has no box of its own")
        XCTAssertTrue(fromMovement.measured)
        let filledIn = try XCTUnwrap(ClubInFrame.Seen(club(12, head: CGPoint(x: 0.3, y: 0.3), source: .interpolated)))
        XCTAssertFalse(filledIn.measured)

        XCTAssertNil(ClubInFrame.Seen(ClubDetection(frameIndex: 1, timestamp: 0, components: [])), "no head, nothing seen")
    }

    func testAClubCutOffBetweenTakeawayAndImpactHasNoPath() {
        let stored = clubs(cutOff: 100 ..< 110)
        let leaving = ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: stored)
        XCTAssertEqual(leaving, .cutOff([.top]))
        XCTAssertEqual(leaving?.hasPath, false)
        XCTAssertEqual(leaving?.sides, [.top])
    }

    /// What happens after impact takes nothing from the path up to the ball
    func testAClubThatLeavesOnlyInTheFollowThroughStayedInForTheSwing() {
        let stored = clubs(cutOff: 210 ..< 230)
        XCTAssertNil(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: stored))
        XCTAssertNil(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: clubs(cutOff: 0 ..< 30)), "nor what happens before the takeaway")
    }

    /// With no swing found the whole clip's club positions are drawn, so the whole clip is judged
    func testWithNoSwingFoundTheWholeClipIsJudged() {
        XCTAssertEqual(ClubInFrame.leaving(during: nil, clubs: clubs(cutOff: 210 ..< 230)), .cutOff([.top]))
        XCTAssertNil(ClubInFrame.leaving(during: nil, clubs: clubs(cutOff: 0 ..< 0)))
    }

    func testAClubThatStayedInOrWasHardlySeenDidNotLeave() {
        XCTAssertNil(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: clubs(cutOff: 0 ..< 0)))
        // Too little of a path to say: nothing is hidden on a guess
        XCTAssertNil(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 60), clubs: clubs(cutOff: 45 ..< 55)))
        XCTAssertNil(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: []))
    }

    // MARK: - To the edge and back

    /// 240 frames of a club whose head goes out by the right edge and comes back: the marks
    /// follow it to the border and sit on it while it is out (`out`), and the detector's box
    /// touches the edge with the head mark `nearest` inside it on the frames either side
    private func clubs(toTheRightEdgeOn out: Range<Int>, boxAtEdgeWithHeadInsideBy nearest: CGFloat = 0.04) -> [ClubDetection] {
        (0 ..< 240).map { index in
            if out.contains(index) {
                return club(index, head: CGPoint(x: 0.998, y: 0.6 - 0.001 * Double(index)), box: CGRect(x: 0.7, y: 0.4, width: 0.3, height: 0.3))
            }
            let beside = (out.lowerBound - 6 ..< out.lowerBound).contains(index) || (out.upperBound ..< out.upperBound + 6).contains(index)
            if beside {
                return club(index, head: CGPoint(x: 1 - nearest, y: 0.6 - 0.001 * Double(index)), box: CGRect(x: 0.7, y: 0.4, width: 0.3, height: 0.3))
            }
            return club(index, head: CGPoint(x: 0.6, y: 0.6 - 0.001 * Double(index)), box: CGRect(x: 0.4, y: 0.3, width: 0.25, height: 0.35))
        }
    }

    func testAHeadThatGoesToTheEdgeAndComesBackStillHasAPath() {
        let leaving = ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: clubs(toTheRightEdgeOn: 80 ..< 100))
        XCTAssertEqual(leaving, .toTheEdge([.right]))
        XCTAssertEqual(leaving?.hasPath, true)
        // The practice-swing check still says the club left: the framing is what it judges
        XCTAssertEqual(ClubInFrame.judge(clubs(toTheRightEdgeOn: 80 ..< 100).compactMap(ClubInFrame.Seen.init)), .out([.right]))
    }

    /// The box touches the edge because the head beside it is as wide as it is: that is a head
    /// seen, close to the edge, and nothing is taken from the path
    func testABoxAtTheEdgeWithTheHeadJustInsideItStayedIn() {
        let stored = clubs(toTheRightEdgeOn: 90 ..< 90)
        XCTAssertNil(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: stored))
        // A "head" marked well inside while the box runs to the edge is not the head's own mark
        let inside = clubs(toTheRightEdgeOn: 90 ..< 90, boxAtEdgeWithHeadInsideBy: 0.12)
        XCTAssertEqual(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: inside), .cutOff([.right]))
    }

    func testRunsOnTheBorder() {
        func path(_ onBorder: [Bool]) -> [CGPoint] { onBorder.map { CGPoint(x: $0 ? 0.995 : 0.5, y: 0.5) } }
        XCTAssertEqual(ClubInFrame.runsOnBorder(path([false, true, true, true, true, false])), [1 ..< 5])
        XCTAssertEqual(ClubInFrame.runsOnBorder(path([false, true, true, true, false])), [], "three in a row can be strays")
        XCTAssertEqual(ClubInFrame.runsOnBorder(path([true, true, true, true, false, false, true, true, true, true, true])), [0 ..< 4, 6 ..< 11])
        XCTAssertEqual(ClubInFrame.runsOnBorder([]), [])
        XCTAssertTrue(ClubInFrame.isOnBorder(CGPoint(x: 0.5, y: 0.005)) && ClubInFrame.isOnBorder(CGPoint(x: 1.01, y: 0.5)))
        // 2% from the edge is a head at the edge, for the framing check, and a head seen, for the path
        XCTAssertFalse(ClubInFrame.isOnBorder(CGPoint(x: 0.5, y: 0.02)))
    }

    /// The head came to the picture's edge, was in sight throughout, and went back: the framing
    /// check says it left (it is too close to say the next swing will stay in), and the path
    /// has nothing taken from it
    func testAHeadThatComesToTheEdgeAndStaysInSightKeepsItsWholePath() {
        let stored = (0 ..< 240).map { index -> ClubDetection in
            let beside = (80 ..< 100).contains(index)
            return club(
                index, head: CGPoint(x: beside ? 0.985 : 0.6, y: 0.6 - 0.001 * Double(index)),
                box: beside ? CGRect(x: 0.7, y: 0.4, width: 0.3, height: 0.3) : CGRect(x: 0.4, y: 0.3, width: 0.25, height: 0.35)
            )
        }
        XCTAssertEqual(ClubInFrame.judge(stored.compactMap(ClubInFrame.Seen.init)), .out([.right]))
        XCTAssertNil(ClubInFrame.leaving(during: swing(takeaway: 40, impact: 200), clubs: stored))
    }

    /// The swings on this Mac in which the head leaves the picture between takeaway and impact
    /// (looked at in the video). Cut off, with no path: the two filmed indoors in which a swing
    /// is found. To the edge and back, with a path up to the border and from it: two range
    /// swings of 20 Nov framed too tightly on the right, and two of the two-camera cut-outs.
    /// A third range swing of that framing (`IMG_0218_swing12`) came within 1.5% of the edge
    /// with its head in sight throughout, and keeps its whole path.
    /// The five indoor clips with no swing found are judged over the whole clip.
    private static let cutOffDuringTheSwing: Set<String> = ["auto_swing_1795330917.837358", "auto_swing_1795330951.45781"]
    private static let toTheEdgeDuringTheSwing: [String: ClubInFrame.Side] = [
        "IMG_0218_swing13": .right, "IMG_0218_swing14": .right, "P2_S13_faceon": .left, "P4_S05_dtl": .left
    ]

    func testTheAnalysedSwingsThatLeaveWhileTheSwingIsMade() throws {
        let repository = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let folders = ["range17", "range20", "twocamera15", "home22"]
            .map { repository.appendingPathComponent("TestResults/club-in-frame-2026-11-22/\($0)") }
        let files = folders.flatMap { folder in
            ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
                .filter { $0.lastPathComponent.hasSuffix("_trajectory.json") }
        }
        try XCTSkipUnless(files.count >= 80, "The analysed swings are not on this Mac (they are kept outside git)")

        var cutOff: Set<String> = []
        var toTheEdge: [String: ClubInFrame.Side] = [:]
        var withoutASwing: [String] = []
        for file in files {
            let name = file.lastPathComponent.replacingOccurrences(of: "_trajectory.json", with: "")
            let trajectory = try JSONDecoder().decode(Trajectory.self, from: Data(contentsOf: file))
            // The run's own account of the swing it found: "takeaway f82, top f226, impact f270"
            let report = (try? String(contentsOf: file.deletingLastPathComponent().appendingPathComponent(name + ".txt"), encoding: .utf8)) ?? ""
            let found = report.firstMatch(of: /takeaway f(\d+), top f\d+, impact f(\d+)/)
            func time(ofFrame frame: Int) -> Double? {
                trajectory.points.first { $0.frameIndex >= frame }.map { $0.time ?? Double($0.frameIndex) / 240 }
            }
            if let found, let takeaway = Int(found.1), let impact = Int(found.2), let from = time(ofFrame: takeaway), let to = time(ofFrame: impact) {
                switch ClubInFrame.leaving(trajectory.seen, from: from, to: to) {
                case .cutOff: cutOff.insert(name)
                case let .toTheEdge(sides): toTheEdge[name] = sides.first
                case nil: break
                }
            } else {
                withoutASwing.append(name)
                guard case .cutOff = ClubInFrame.leaving(trajectory.seen, from: nil, to: nil) else {
                    XCTFail("\(name): no swing found, and the club is cut off by the picture in the clip")
                    continue
                }
            }
        }
        XCTAssertEqual(cutOff, Self.cutOffDuringTheSwing)
        XCTAssertEqual(toTheEdge, Self.toTheEdgeDuringTheSwing)
        XCTAssertEqual(withoutASwing.count, 5, "the five indoor clips in which no swing is found")
    }
}
