// MARK: - ProgressSummary.swift

// FlushedGolf - The numbers on Progress: the last 7 days, the swing closest to your usual tempo,
// and tempo by practice day; and how each is written
//
// Stage 5 of Docs/LONG_TERM_PLAN_2026-11-18.md (18 Nov 2026), from APP_EXPERIENCE_PLAN 3.7: a
// summary of what is measured, no streaks or grades. Only tempo from a found swing reaches here
// (stage 2: no guessed tempo). The chart's points and its axes moved here from the view when
// Progress was rebuilt (redesign R5, 19 Nov 2026).

import FlushedGolfCore
import Foundation

// MARK: - ProgressSummary

enum ProgressSummary {
    /// One swing as Progress sees it
    struct Swing: Equatable {
        let id: UUID
        let date: Date
        /// Backswing to downswing; nil when it was not measured
        let tempo: Double?
        /// Where the camera stood: tempo is compared only within one view
        let view: DetectedCameraView
        /// Still being analysed, or waiting to be: no tempo yet, which is not a tempo not measured
        var isAnalysing = false
    }

    struct Week: Equatable {
        /// Swings filmed or imported in the window, with or without a tempo
        let swings: Int
        /// Runs of swings no more than `SwingSession.gap` apart
        let sessions: Int
        /// The view the tempo figures keep to (`tempoView`)
        let tempoView: DetectedCameraView
        /// Swings filmed that way with a tempo: the average, spread and typical swing are theirs
        let measured: Int
        /// Swings with a tempo filmed another way, left out of the tempo figures
        let otherViews: Int
        /// Swings with no tempo yet: their analysis has not ended
        var analysing = 0
        let averageTempo: Double?
        /// How far tempo usually strays from the average: the standard deviation. Needs two tempos.
        let spread: Double?
        /// The swing whose tempo is closest to the average, or nearly (`typicalLeeway`) and written as
        /// the average is; the newest on a tie
        let typical: UUID?
    }

    /// The window: today and the six days before it, from the start of the first day
    static func windowStart(now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
    }

    /// How far back the golfer's usual looks: the view the Report Card keeps to, and its band
    static let usualWindow: TimeInterval = 30 * 24 * 60 * 60

    /// The view the Report Card's tempo keeps to: the one with more swings with a tempo in the
    /// last 30 days (or ever, when there are none), from behind on a tie; swings with no view set
    /// only when no swing has one. Face on, the same swing reads a higher tempo (decision C4).
    static func tempoView(_ all: [Swing], now: Date) -> DetectedCameraView {
        let withTempo = all.filter { ($0.tempo ?? 0) > 0 && $0.date <= now }
        let recent = withTempo.filter { now.timeIntervalSince($0.date) <= usualWindow }
        let views = (recent.isEmpty ? withTempo : recent).map(\.view)
        return TempoByView.mainView(views) ?? (views.isEmpty ? .downTheLine : .unknown)
    }

    /// The golfer's own usual for `view` (decision C6, 7 Dec 2026): the middle half of the last
    /// 30 days' tempos filmed that way, from the lower quartile to the upper. Nil under
    /// `TempoAgainstOwn.minimumForUsual` swings, as the review's usual.
    static func ownBand(_ all: [Swing], view: DetectedCameraView, now: Date) -> ClosedRange<Double>? {
        let tempos = all
            .filter { $0.view == view && $0.date <= now && now.timeIntervalSince($0.date) <= usualWindow }
            .compactMap(\.tempo).filter { $0.isFinite && $0 > 0 }
            .sorted()
        guard tempos.count >= TempoAgainstOwn.minimumForUsual else { return nil }
        func quartile(_ fraction: Double) -> Double {
            let position = fraction * Double(tempos.count - 1)
            let below = Int(position.rounded(.down)), above = Int(position.rounded(.up))
            return tempos[below] + (tempos[above] - tempos[below]) * (position - Double(below))
        }
        return quartile(0.25) ... quartile(0.75)
    }

    static func week(_ all: [Swing], now: Date, gap: TimeInterval, calendar: Calendar = .current) -> Week {
        let start = windowStart(now: now, calendar: calendar)
        let inWindow = all.filter { $0.date >= start && $0.date <= now }.sorted { $0.date < $1.date }
        let view = tempoView(all, now: now)
        let hasTempo: (Swing) -> Bool = { ($0.tempo ?? 0) > 0 && ($0.tempo ?? 0).isFinite }
        let otherViews = inWindow.count { hasTempo($0) && $0.view != view }
        let inWindowOfView = inWindow.filter { $0.view == view }
        let tempos = inWindowOfView.compactMap(\.tempo).filter { $0.isFinite && $0 > 0 }
        let average = tempos.isEmpty ? nil : tempos.reduce(0, +) / Double(tempos.count)
        var spread: Double?
        if let average, tempos.count >= 2 {
            let variance = tempos.map { ($0 - average) * ($0 - average) }.reduce(0, +) / Double(tempos.count)
            spread = variance.squareRoot()
        }
        var typical: UUID?
        if let average {
            // One whose tempo is written as the average is, where one is nearly as close as the
            // closest: 3½:1 looked unlike an average of 3:1 though it was the closest by a hair
            let withTempo = inWindowOfView.filter(hasTempo)
            func distance(_ swing: Swing) -> Double { abs((swing.tempo ?? 0) - average) }
            let nearest = withTempo.map(distance).min() ?? 0
            let alike = withTempo.filter {
                SwingText.tempo($0.tempo ?? 0) == SwingText.tempo(average) && distance($0) <= nearest + typicalLeeway
            }
            typical = (alike.isEmpty ? withTempo : alike)
                .min { a, b in
                    let da = abs((a.tempo ?? 0) - average)
                    let db = abs((b.tempo ?? 0) - average)
                    return da == db ? a.date > b.date : da < db
                }?.id
        }
        return Week(
            swings: inWindow.count,
            sessions: sessions(inWindow.map(\.date), gap: gap),
            tempoView: view,
            measured: tempos.count,
            otherViews: otherViews,
            analysing: inWindow.count { !hasTempo($0) && $0.isAnalysing },
            averageTempo: average,
            spread: spread,
            typical: typical
        )
    }

    /// Runs of times no more than `gap` apart (times in any order)
    static func sessions(_ dates: [Date], gap: TimeInterval) -> Int {
        let sorted = dates.sorted()
        guard var last = sorted.first else { return 0 }
        var count = 1
        for date in sorted.dropFirst() {
            if date.timeIntervalSince(last) > gap { count += 1 }
            last = date
        }
        return count
    }

    // MARK: Tempo by practice day

    /// One practice day on the chart: the mean tempo of that day's swings that have one
    struct TempoPoint: Identifiable, Equatable {
        let day: Date
        let ratio: Double
        /// How many swings the mean is from
        let count: Int
        var id: Date { day }
    }

    /// How much further from the average than the closest the swing of the week may be: half of what
    /// the measurement can tell apart (0.4)
    static let typicalLeeway = 0.2

    /// The chart's line without the golfer's own band: about what a small study of tour players
    /// measured. A line, not a band to aim at (25 Dec 2026: a green 2.8 to 3.2 put a tempo of 4:1,
    /// "in the usual range" on its own screen, far outside what looked like the target).
    static let tourTempo = 3.0
    /// What the chart always has in the picture then: the line, with a little room
    static let aroundTour: ClosedRange<Double> = 2.8 ... 3.2

    /// A point for each day with a measured tempo, oldest first
    static func tempoByDay(_ all: [Swing], calendar: Calendar = .current) -> [TempoPoint] {
        Dictionary(grouping: all) { calendar.startOfDay(for: $0.date) }
            .compactMap { day, swings in
                let tempos = swings.compactMap(\.tempo).filter { $0.isFinite && $0 > 0 }
                guard !tempos.isEmpty else { return nil }
                return TempoPoint(day: day, ratio: tempos.reduce(0, +) / Double(tempos.count), count: tempos.count)
            }
            .sorted { $0.day < $1.day }
    }

    /// The chart's days: every practice day, and never less than the last week. With one practice
    /// day the axis showed hours ("00") until 18 Nov 2026.
    static func chartDays(_ points: [TempoPoint], now: Date, calendar: Calendar = .current) -> ClosedRange<Date> {
        let today = calendar.startOfDay(for: now)
        let weekAgo = calendar.date(byAdding: .day, value: -6, to: today) ?? today
        let start = min(points.first?.day ?? weekAgo, weekAgo)
        let end = calendar.date(byAdding: .day, value: 1, to: max(points.last?.day ?? today, today)) ?? today
        return start ... end
    }

    /// Days between the chart's labels: about four labels whatever the span, or as many as asked
    /// (two at the accessibility text sizes, where four ran into each other)
    static func labelStride(_ days: ClosedRange<Date>, labels: Int = 4, calendar: Calendar = .current) -> Int {
        let count = calendar.dateComponents([.day], from: days.lowerBound, to: days.upperBound).day ?? 7
        return max(1, Int((Double(count) / Double(max(labels, 1))).rounded(.up)))
    }

    /// The chart's tempos: the points and the golfer's band or the line at 3:1, with room above and below
    static func chartTempos(_ points: [TempoPoint], band: ClosedRange<Double> = aroundTour) -> ClosedRange<Double> {
        let values = points.map(\.ratio) + [band.lowerBound, band.upperBound]
        return ((values.min() ?? band.lowerBound) - 0.2) ... ((values.max() ?? band.upperBound) + 0.2)
    }

    /// The tempos written up the chart's side: each whole one in the picture ("3:1", "4:1"), or
    /// each half ("3:1", "3½:1") where fewer than two whole ones fit, as one label is no scale.
    /// `halves` false at the largest text sizes, where labels half a tempo apart overlap.
    static func chartTempoLabels(_ points: [TempoPoint], band: ClosedRange<Double> = aroundTour, halves: Bool = true) -> [Double] {
        let range = chartTempos(points, band: band)
        func steps(of size: Double) -> [Double] {
            let first = Int((range.lowerBound / size).rounded(.up)), last = Int((range.upperBound / size).rounded(.down))
            return first <= last ? (first ... last).map { Double($0) * size } : []
        }
        let whole = steps(of: 1)
        return whole.count >= 2 || !halves ? whole : steps(of: 0.5)
    }

    /// Whether the week can say how tempo varies swing to swing: it takes two swings with a tempo
    static func showsSpread(_ week: Week) -> Bool { week.spread != nil }
}

// MARK: - ProgressText

/// How Progress writes its numbers
enum ProgressText {
    /// What stands where there is no number yet
    static let none = "–"

    /// "3.3:1"
    static func tempo(_ ratio: Double?) -> String {
        ratio.map(SwingText.tempo) ?? none
    }

    /// How far tempo strays from its average, in a word. Tempo is good to about 0.4 (measured
    /// 20 Nov 2026), so a figure such as "±0.2" claimed more than can be told apart.
    static func spread(_ value: Double?) -> String {
        guard let value else { return none }
        return value < 0.5 ? "Steady" : value <= 1 ? "Varies" : "Varies a lot"
    }

    static func swings(_ count: Int) -> String { count == 1 ? "swing" : "swings" }
    static func sessions(_ count: Int) -> String { count == 1 ? "session" : "sessions" }

    /// What the week's numbers rest on, when it isn't plain
    static func note(_ week: ProgressSummary.Week) -> String? {
        let facts = facts(week)
        return facts.isEmpty ? nil : facts.map(\.text).joined(separator: " ")
    }

    /// One fact under the week's figures, with the symbol it is shown beside
    struct Fact: Equatable {
        enum Kind: Equatable {
            /// Which swings the tempo came from: one view
            case view
            /// Swings with no tempo: a swing may have been found in them all the same
            case notMeasured
            /// Swings whose analysis has not ended
            case analysing
            /// What a figure means
            case meaning
            /// Nothing to show
            case empty
        }

        let kind: Kind
        let text: String
    }

    /// The week's facts, each a row of its own (the owner, 7 Dec 2026: three facts ran together in
    /// one paragraph)
    static func facts(_ week: ProgressSummary.Week) -> [Fact] {
        if week.swings == 0 { return [Fact(kind: .empty, text: "No swings in the last 7 days.")] }
        var facts: [Fact] = []
        let notMeasured = week.swings - week.measured - week.otherViews - week.analysing
        if week.otherViews > 0 {
            let left = "\(week.otherViews) filmed another way \(week.otherViews == 1 ? "is" : "are") left out."
            // Facts only: why the views are kept apart is coach text (`TempoByView.Words`)
            facts.append(Fact(
                kind: .view,
                text: week.measured == 0
                    ? "No tempo this week from swings \(TempoByView.filmed(week.tempoView)); \(left)"
                    : "Tempo is only from the \(TempoByView.swings(week.measured, week.tempoView)); \(left)"
            ))
            if notMeasured > 0 {
                facts.append(Fact(kind: .notMeasured, text: "Tempo wasn't measured in \(notMeasured) of \(week.swings)."))
            }
        } else if week.analysing > 0 {
            if notMeasured > 0 {
                facts.append(Fact(kind: .notMeasured, text: "Tempo wasn't measured in \(notMeasured) of \(week.swings)."))
            }
        } else if week.measured == 0 {
            facts.append(Fact(kind: .notMeasured, text: "Tempo wasn't measured in \(week.swings == 1 ? "this swing" : "these swings")."))
        } else if week.measured < week.swings {
            facts.append(Fact(kind: .notMeasured, text: "Tempo is from \(week.measured) of \(week.swings) swings; it wasn't measured in the rest."))
        }
        if week.analysing > 0 {
            facts.append(Fact(kind: .analysing, text: week.analysing == 1 ? "1 swing is still being analysed." : "\(week.analysing) swings are still being analysed."))
        }
        if week.spread != nil {
            facts.append(Fact(
                kind: .meaning,
                text: "Steady means your tempo strays less than half a point from your average, which is as fine as the app can tell."
            ))
        }
        return facts
    }

    /// Under the latest tempo: "today", or "17 Nov"
    static func day(_ day: Date, now: Date = .now, calendar: Calendar = .current) -> String {
        calendar.isDate(day, inSameDayAs: now) ? "today" : day.formatted(.dateTime.day().month(.abbreviated))
    }

    /// The latest tempo, read out: "Latest tempo 3.4 to 1, today, from 3 swings"
    static func latestSpoken(_ point: ProgressSummary.TempoPoint, now: Date = .now, calendar: Calendar = .current) -> String {
        "Latest tempo about " + SwingObservations.Tempo.spoken(point.ratio) + ", " + day(point.day, now: now, calendar: calendar)
            + (point.count == 1 ? ", from 1 swing" : ", from \(point.count) swings")
    }

    /// "Swing 4 · Today"
    static func typical(number: Int, recordedAt: Date) -> String {
        "Swing \(number) · " + SwingText.dayTitle(recordedAt)
    }
}
