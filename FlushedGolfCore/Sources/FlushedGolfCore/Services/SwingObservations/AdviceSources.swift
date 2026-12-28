// MARK: - AdviceSources.swift

// FlushedGolf - The sources the coach's sentences rest on (coach plan stage 4)
//
// Written by Scripts/advice_sources.py from the research library: do not edit by hand.
// `Scripts/advice_sources.py --check` (in the gate) fails when this is out of date.

import Foundation

public enum AdviceSources {
    public struct Source: Equatable, Sendable, Identifiable {
        /// The source's id in the research library's register
        public let id: String
        public let authors: String
        public let year: String
        public let title: String
        public let venue: String
        /// Where it can be read; nil when the register gives no address
        public let link: URL?
        /// The library entries that rest on it and that a sentence cites
        public let entries: [String]
    }

    public static let all: [Source] = [
        Source(id: "BIO-13", authors: "Ball KA, Best RJ", year: "2007", title: "Different centre of pressure patterns within the golf stroke I: cluster analysis; and II: group-based analysis (two papers)",
               venue: "J Sports Sciences 25", link: URL(string: "https://doi.org/10.1080/02640410600874971"), entries: ["T3-FND-014"]),
        Source(id: "BIO-15", authors: "Cheng KJ, Mori K, Lee B, Martinez A, Baek S, Alvis HB, Kwon YH", year: "2025", title: "Effects of on-plane wrist release style on morphological, temporal, and kinematic swing characteristics in golf drives performed by skilled male golfers",
               venue: "Sports Biomechanics 24", link: URL(string: "https://doi.org/10.1080/14763141.2025.2547277"), entries: ["T3-FND-014"]),
        Source(id: "BIO-22", authors: "Coleman S, Anderson D", year: "2007", title: "An examination of the planar nature of golf club motion in the swings of experienced players",
               venue: "J Sports Sciences 25", link: URL(string: "https://doi.org/10.1080/02640410601113239"), entries: ["T3-FND-014", "T3-POS-002"]),
        Source(id: "BF-02", authors: "T. W. Corke, N. F. Betzler, E. S. Wallace, S. R. Otto", year: "2021", title: "Predicting golf ball launch characteristics using iron clubhead presentation variables and the influence of mishits",
               venue: "Proc IMechE Part P (J Sports Eng Tech)", link: URL(string: "https://doi.org/10.1177/1754337120987857"), entries: ["C1-DGN-002", "T1-MSR-009"]),
        Source(id: "INS-29", authors: "Golf Canada", year: "10 Nov 2017", title: "Tip: Learn from your mistakes",
               venue: "golfcanada.ca", link: URL(string: "https://www.golfcanada.ca/articles/tip-learn-from-your-mistakes/"), entries: ["T1-MSR-009"]),
        Source(id: "BIO-29", authors: "Grober RD", year: "2010", title: "Measuring Tempo, Rhythm, Timing, and the Torques that Generate Power in the Golf Swing",
               venue: "arXiv preprint 1001.1137 (no journal reference)", link: URL(string: "https://arxiv.org/abs/1001.1137"), entries: ["T3-FND-001", "T3-FND-002"]),
        Source(id: "BIO-28", authors: "Grober RD, Cholewicki J", year: "2006", title: "Towards a Biomechanical Understanding of Tempo in the Golf Swing",
               venue: "arXiv preprint physics/0611291 (no journal reference)", link: URL(string: "https://arxiv.org/abs/physics/0611291"), entries: ["T3-FND-001", "T3-FND-002", "T3-FND-003", "T3-MSR-001"]),
        Source(id: "ML-23", authors: "Guadagnoli, Holcomb, Davis", year: "2002", title: "The efficacy of video feedback for learning the golf swing",
               venue: "Journal of Sports Sciences 20(8):615–622", link: URL(string: "https://doi.org/10.1080/026404102320183176"), entries: ["C3-PRN-002"]),
        Source(id: "BIO-04", authors: "Han KH, Como C, Kim J, Hung CJ, Hasan M, Kwon YH", year: "2019", title: "Effects of pelvis-shoulders torsional separation style on kinematic sequence in golf driving",
               venue: "Sports Biomechanics 18", link: URL(string: "https://doi.org/10.1080/14763141.2019.1629617"), entries: ["T3-FND-014"]),
        Source(id: "BIO-19", authors: "Horan SA, Evans K, Kavanagh JJ", year: "2011", title: "Movement variability in the golf swing of male and female skilled golfers",
               venue: "Medicine & Science in Sports & Exercise 43", link: URL(string: "https://doi.org/10.1249/mss.0b013e318210fe03"), entries: ["T3-FND-014"]),
        Source(id: "BIO-30", authors: "Hunter HH, Ugbolue UC, Sorbie GG, Lam WK, Grace FM, Dello Iacono A, Liang M, Dutheil F, Gu Y, Baker JS", year: "2022", title: "An evaluation of temporal and club angle parameters during golf swings using low cost video analyses packages",
               venue: "Scientific Reports 12", link: URL(string: "https://doi.org/10.1038/s41598-022-17175-2"), entries: ["C1-DGN-003", "T3-CON-001", "T3-FND-002", "T3-FND-003", "T3-FND-012", "T3-MSR-001"]),
        Source(id: "BIO-52", authors: "Khuyagbaatar B, Purevsuren T, Kim YH", year: "2019", title: "Kinematic determinants of performance parameters during golf swing",
               venue: "Proc IMechE Part H 233(5):554–561", link: URL(string: "https://doi.org/10.1177/0954411919838643"), entries: ["T3-FND-014"]),
        Source(id: "ML-24", authors: "Masters", year: "1992", title: "Knowledge, knerves and know-how: the role of explicit versus implicit knowledge in the breakdown of a complex motor skill under pressure",
               venue: "British Journal of Psychology 83(3):343–358 (Wiley)", link: URL(string: "https://doi.org/10.1111/j.2044-8295.1992.tb02446.x"), entries: ["C1-PRN-001"]),
        Source(id: "ML-25", authors: "Maxwell, Masters, Kerr, Weedon", year: "2001", title: "The implicit benefit of learning without errors",
               venue: "Quarterly Journal of Experimental Psychology A 54(4):1049–1068", link: URL(string: "https://doi.org/10.1080/713756014"), entries: ["C1-PRN-001"]),
        Source(id: "BIO-26", authors: "Morrison A, Wells J", year: "2025", title: "Evaluation of shaft angle to ball-to-target line as a predictor of horizontal delivery plane angle in the golf swing",
               venue: "Sports Biomechanics 24", link: URL(string: "https://doi.org/10.1080/14763141.2024.2315253"), entries: ["C1-DGN-005", "T3-FND-011"]),
        Source(id: "BF-51", authors: "A. Morrison, D. McGrath, E. S. Wallace", year: "2018", title: "Analysis of the delivery plane in the golf swing using principal components",
               venue: "Proc IMechE Part P 232(4):295–304", link: URL(string: "https://doi.org/10.1177/1754337117751729"), entries: ["T3-FND-011"]),
        Source(id: "ML-15", authors: "Schmidt, Young, Swinnen, Shapiro", year: "1989", title: "Summary knowledge of results for skill acquisition: support for the guidance hypothesis",
               venue: "J Exp Psychol: Learning, Memory, and Cognition 15(2):352–359", link: URL(string: "https://doi.org/10.1037/0278-7393.15.2.352"), entries: ["C3-PRN-002"]),
        Source(id: "BIO-49", authors: "Smith AC, Roberts JR, Wallace ES, Kong P, Forrester SE", year: "2016", title: "Comparison of Two- and Three-Dimensional Methods for Analysis of Trunk Kinematic Variables in the Golf Swing",
               venue: "J Applied Biomechanics 32", link: URL(string: "https://doi.org/10.1123/jab.2015-0032"), entries: ["C1-DGN-003"]),
        Source(id: "ML-33", authors: "Soderstrom, Bjork", year: "2015", title: "Learning versus performance: an integrative review",
               venue: "Perspectives on Psychological Science 10(2):176–199", link: URL(string: "https://doi.org/10.1177/1745691615569000"), entries: ["C3-PRN-002", "C7-PRN-001"]),
        Source(id: "BF-48", authors: "TrackMan Editorial Team", year: "2016", title: "What is Swing Direction?",
               venue: "trackman.com", link: URL(string: "https://www.trackman.com/blog/what-is-swing-direction"), entries: ["T3-CHR-010"]),
        Source(id: "BF-23", authors: "TrackMan Editorial Team", year: "2024", title: "Spin Axis",
               venue: "trackman.com", link: URL(string: "https://www.trackman.com/blog/golf/spin-axis"), entries: ["T1-MSR-009"]),
        Source(id: "BF-28", authors: "TrackMan Editorial Team (N. Bergdahl, H. Marr)", year: "2025", title: "Trackman Talks: The true impact factors",
               venue: "trackman.com", link: URL(string: "https://www.trackman.com/blog/golf/trackman-talks-the-true-impact-factors"), entries: ["T3-FND-011"]),
        Source(id: "BF-01", authors: "P. Wood, E. Henrikson, C. Broadie (PING engineering)", year: "2018", title: "The Influence of Face Angle and Club Path on the Resultant Launch Angle of a Golf Ball",
               venue: "Proceedings (MDPI) 2(6):249; ISEA 2018 conference", link: URL(string: "https://doi.org/10.3390/proceedings2060249"), entries: ["C1-DGN-002", "T1-MSR-009"]),
        Source(id: "BIO-53", authors: "Xiao Y, Zhang T, Huang R, Ma Y, Zheng W", year: "2026", title: "Statistical parametric mapping analysis of upper limb joint coordination and variability differences during the downswing phase of the golf swing",
               venue: "Frontiers in Sports and Active Living 8:1820927", link: URL(string: "https://doi.org/10.3389/fspor.2026.1820927"), entries: ["T3-FND-014"]),
        Source(id: "BIO-54", authors: "Zhang Y, Liu H, Liu C", year: "2026", title: "The effect of joint angles on shot performance during the swing with different clubs among female professional golfers",
               venue: "Frontiers in Sports and Active Living", link: URL(string: "https://doi.org/10.3389/fspor.2026.1867187"), entries: ["T3-FND-014"]),
    ]
}
