import CoreGraphics
import FlushedGolfCore

// MARK: - FramingCheck

/// Whether the golfer is framed so the whole swing stays in the picture, judged from the body
/// the camera sees before a session starts.
///
/// Until 17 Nov 2026 the camera screen showed "3–4 m away, whole swing in frame" in green whatever
/// the camera saw. On the two-camera session of 15 Nov the club left the frame on the close
/// set-ups, and the detector then marks the picture's edge as the club head. The limits are that
/// session's: from behind a golfer up to about 40% of the picture's height keeps the club in;
/// face on, where the swing is nearly twice as wide as the golfer is tall, about 30%; and a
/// club's length of sky is needed above the head.
enum FramingCheck: String, Equatable {
    /// No body, or not enough of one, in the picture
    case noGolfer
    /// Feet or head at the picture's edge
    case cutOff
    /// So close that the club will leave the picture
    case tooClose
    /// So small that the club head is only a few pixels
    case tooFar
    case good

    var isOK: Bool { self == .good }

    var text: String {
        switch self {
        case .noGolfer: "Stand where you'll swing to check the framing"
        case .cutOff: "Your head or feet are out of the picture"
        case .tooClose: "Move the phone back: the club will leave the picture"
        case .tooFar: "Move the phone closer"
        case .good: "Whole swing in frame"
        }
    }

    /// Said aloud before a session: the chips can't be read from the mat. Nil with nobody there, and
    /// for "too far", which only the chip says: a body that small is most likely somebody else.
    var spoken: String? {
        switch self {
        case .noGolfer, .tooFar: nil
        case .cutOff: "Your head or feet are out of the picture."
        case .tooClose: "Move the phone back. The club will leave the picture."
        case .good: "Framing is good."
        }
    }

    /// The golfer's height in the picture, eyes (nose) to ankles, as a share of its height, with
    /// where the head and feet are. Nil without a nose and an ankle the pose is sure of.
    static func extent(of pose: FrameKeypoints?) -> (head: CGFloat, feet: CGFloat)? {
        guard let pose, let nose = pose.keypoint(at: .nose), nose.confidence >= 0.3 else { return nil }
        let ankles = [pose.keypoint(at: .leftAnkle), pose.keypoint(at: .rightAnkle)]
            .compactMap(\.self).filter { $0.confidence >= 0.3 }
        guard let feet = ankles.map(\.y).max() else { return nil }
        return (CGFloat(nose.y), CGFloat(feet))
    }

    static func judge(pose: FrameKeypoints?, faceOn: Bool) -> FramingCheck {
        guard let extent = extent(of: pose) else { return .noGolfer }
        return judge(head: extent.head, feet: extent.feet, faceOn: faceOn)
    }

    /// - Parameters:
    ///   - head: The nose's height in the picture, 0 at the top
    ///   - feet: The lower ankle's, 1 at the bottom
    static func judge(head: CGFloat, feet: CGFloat, faceOn: Bool) -> FramingCheck {
        let height = feet - head
        guard height > 0.05 else { return .noGolfer }
        if feet > 0.97 || head < 0.03 { return .cutOff }
        // Too tall in the picture, or no room above the head for the club at the top
        if height > (faceOn ? 0.30 : 0.40) || head < 0.45 * height { return .tooClose }
        if height < 0.16 { return .tooFar }
        return .good
    }
}

// MARK: - FramingTeller

/// Which framing answer to say aloud before a session starts, and when (25 Dec 2026): once the
/// golfer has stood still enough for one answer to hold, and each answer once. After they have been
/// out of the picture (moving the phone, say) it starts afresh, so the new place is judged aloud too.
struct FramingTeller {
    /// Seconds between looks
    static let interval: Double = 0.5
    /// Looks in a row that must agree: two seconds. A look that finds nobody neither helps nor breaks it.
    static let settled = 4
    /// Looks in a row with nobody in the picture before it starts afresh: three seconds
    static let gone = 6

    private var held: FramingCheck?
    private var looks = 0
    private var missed = 0
    private var said: Set<FramingCheck> = []

    /// The answer to say now, if any
    mutating func look(_ check: FramingCheck) -> FramingCheck? {
        guard check != .noGolfer else {
            missed += 1
            if missed >= Self.gone { self = FramingTeller() }
            return nil
        }
        missed = 0
        looks = check == held ? looks + 1 : 1
        held = check
        guard looks >= Self.settled, !said.contains(check) else { return nil }
        said.insert(check)
        return check
    }
}
