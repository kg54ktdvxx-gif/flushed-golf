import FlushedGolfCore

// MARK: - Phase Frame Detection

extension VideoPlayerViewModel {
    // Takeaway, top and impact come only from the swing found from the club's own motion
    // (`SwingFinder`). With no swing found there are none.
    //
    // Until 18 Nov 2026 each had a chain of guesses when no swing was found: the phase models'
    // labels (wrong on three of five clips), then the highest or lowest club head in the first part
    // of the clip. They put marks, the trail's colours and the review window in confident places
    // on clips where the swing could not be followed (Docs/APP_STATUS_AUDIT_2026-11-18.md, finding 3).

    /// The impact frame of the found swing
    var impactFrameIndex: Int? {
        clubSwing?.impact.frameIndex
    }

    /// The top of the backswing of the found swing
    var topFrameIndex: Int? {
        clubSwing?.top.frameIndex
    }

    /// The takeaway of the found swing: the last still moment before the backswing
    var takeawayFrameIndex: Int? {
        clubSwing?.takeaway.frameIndex
    }
}
