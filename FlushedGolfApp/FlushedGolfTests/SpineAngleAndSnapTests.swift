@testable import FlushedGolf
import FlushedGolfCore
import XCTest

/// Spine angle overlay geometry and the joints drawings snap to
final class SpineAngleAndSnapTests: XCTestCase {
    /// 9:16 video drawn at 900 × 1600 points
    private let videoRect = CGRect(x: 0, y: 0, width: 900, height: 1600)

    private func pose(
        leftShoulder: SIMD2<Float>,
        rightShoulder: SIMD2<Float>,
        leftHip: SIMD2<Float>,
        rightHip: SIMD2<Float>,
        confidence: Float = 0.9
    ) -> FrameKeypoints {
        var keypoints = Array(repeating: Keypoint2D(x: 0, y: 0, confidence: 0), count: 17)
        keypoints[KeypointIndex.leftShoulder.rawValue] = Keypoint2D(position: leftShoulder, confidence: confidence)
        keypoints[KeypointIndex.rightShoulder.rawValue] = Keypoint2D(position: rightShoulder, confidence: confidence)
        keypoints[KeypointIndex.leftHip.rawValue] = Keypoint2D(position: leftHip, confidence: confidence)
        keypoints[KeypointIndex.rightHip.rawValue] = Keypoint2D(position: rightHip, confidence: confidence)
        return FrameKeypoints(
            frameId: UUID(),
            frameIndex: 0,
            timestamp: 0,
            keypoints: keypoints,
            boundingBox: NormalizedRect(x: 0.3, y: 0.1, width: 0.4, height: 0.8)
        )
    }

    // MARK: - Spine angle

    func testUprightSpine_isZero() throws {
        let keypoints = pose(
            leftShoulder: [0.45, 0.4], rightShoulder: [0.55, 0.4],
            leftHip: [0.45, 0.6], rightHip: [0.55, 0.6]
        )
        let spine = try XCTUnwrap(SpineAngleOverlayView.spine(from: keypoints, videoRect: videoRect, threshold: 0.3))
        XCTAssertEqual(spine.degrees, 0, accuracy: 1e-6)
        // Keypoints are Float, so allow for its precision
        XCTAssertEqual(spine.hips.x, 450, accuracy: 1e-3)
        XCTAssertEqual(spine.hips.y, 960, accuracy: 1e-3)
        XCTAssertEqual(spine.shoulders.x, 450, accuracy: 1e-3)
        XCTAssertEqual(spine.shoulders.y, 640, accuracy: 1e-3)
    }

    func testForwardBend_measuredInVideoSpace() throws {
        // Shoulder centre 0.1 of the width ahead and 0.2 of the height above the hips: 90 × 320 points
        let keypoints = pose(
            leftShoulder: [0.55, 0.4], rightShoulder: [0.65, 0.4],
            leftHip: [0.45, 0.6], rightHip: [0.55, 0.6]
        )
        let spine = try XCTUnwrap(SpineAngleOverlayView.spine(from: keypoints, videoRect: videoRect, threshold: 0.3))
        let expected = atan2(90.0, 320.0) * 180 / .pi // 15.7°, not the 26.6° normalized coordinates would give
        XCTAssertEqual(Double(spine.degrees), expected, accuracy: 1e-4)
    }

    func testBendEitherWay_readsTheSame() throws {
        let ahead = pose(leftShoulder: [0.55, 0.4], rightShoulder: [0.65, 0.4], leftHip: [0.45, 0.6], rightHip: [0.55, 0.6])
        let behind = pose(leftShoulder: [0.35, 0.4], rightShoulder: [0.45, 0.4], leftHip: [0.45, 0.6], rightHip: [0.55, 0.6])
        let a = try XCTUnwrap(SpineAngleOverlayView.spine(from: ahead, videoRect: videoRect, threshold: 0.3))
        let b = try XCTUnwrap(SpineAngleOverlayView.spine(from: behind, videoRect: videoRect, threshold: 0.3))
        XCTAssertEqual(a.degrees, b.degrees, accuracy: 1e-6)
    }

    func testLowConfidenceJoint_noSpine() {
        let keypoints = pose(
            leftShoulder: [0.45, 0.4], rightShoulder: [0.55, 0.4],
            leftHip: [0.45, 0.6], rightHip: [0.55, 0.6],
            confidence: 0.1
        )
        XCTAssertNil(SpineAngleOverlayView.spine(from: keypoints, videoRect: videoRect, threshold: 0.3))
        XCTAssertNil(SpineAngleOverlayView.spine(from: nil, videoRect: videoRect, threshold: 0.3))
    }

    // MARK: - Snap joints

    func testSnapJoints_mapIntoVideoRectAndAddCentres() throws {
        let rect = CGRect(x: 50, y: 100, width: 900, height: 1600)
        let keypoints = pose(
            leftShoulder: [0.45, 0.4], rightShoulder: [0.55, 0.4],
            leftHip: [0.45, 0.6], rightHip: [0.55, 0.6]
        )
        let joints = SnapJoint.joints(from: keypoints, videoRect: rect)
        let leftHip = try XCTUnwrap(joints.first { $0.name == "Left hip" })
        XCTAssertEqual(leftHip.point.x, 50 + 0.45 * 900, accuracy: 1e-3)
        XCTAssertEqual(leftHip.point.y, 100 + 0.6 * 1600, accuracy: 1e-3)
        let hips = try XCTUnwrap(joints.first { $0.name == "Centre of hips" })
        XCTAssertEqual(hips.point.x, 500, accuracy: 1e-3)
        XCTAssertNotNil(joints.first { $0.name == "Centre of shoulders" })
        XCTAssertNil(joints.first { $0.name == "Nose" }, "Zero-confidence joints are not offered")
    }

    func testSnapJoints_emptyWithoutPose() {
        XCTAssertTrue(SnapJoint.joints(from: nil, videoRect: videoRect).isEmpty)
        XCTAssertTrue(SnapJoint.joints(from: pose(
            leftShoulder: [0.45, 0.4], rightShoulder: [0.55, 0.4], leftHip: [0.45, 0.6], rightHip: [0.55, 0.6]
        ), videoRect: .zero).isEmpty)
    }
}
