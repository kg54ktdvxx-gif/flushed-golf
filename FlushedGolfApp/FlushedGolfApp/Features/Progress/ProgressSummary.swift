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
        /// Backswing to downswing; nil when no swing was found
        let tempo: Double?
    }

    struct Week: Equatable {
        /// Swings filmed or imported in the window, with or without a tempo
        let swings: Int
        /// Runs of swings no more than `SwingSession.gap` apart
        let sessions: Int
        /// Swings with a tempo
        let measured: Int
        let averageTempo: Double?
        /// How far tempo usually strays from the average: the standard deviation. Needs two tempos.
        let spread: Double?
        /// The swing whose tempo is closest to the average; the newest on a tie
        let typical: UUID?
    }

    /// The window: today and the six days before it, from the start of the first day
    static func windowStart(now: Date, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .day, value: -6, to: calendar.startOfDay(for: now)) ?? now
    }

    static func week(_ all: [Swing], now: Date, gap: TimeInterval, calendar: Calendar = .current) -> Week {
        let start = windowStart(now: now, calendar: calendar)
        let inWindow = all.filter { $0.date >= start && $0.date <= now }.sorted { $0.date < $1.date }
        let tempos = inWindow.compactMap(\.tempo).filter { $0.isFinite && $0 > 0 }
        let average = tempos.isEmpty ? nil : tempos.reduce(0, +) / Double(tempos.count)
        var spread: Double?
        if let average, tempos.count >= 2 {
            let variance = tempos.map { ($0 - average) * ($0 - average) }.reduce(0, +) / Double(tempos.count)
            spread = variance.squareRoot()
        }
        var typical: UUID?
        if let average {
            typical = inWindow
                .filter { ($0.tempo ?? 0) > 0 && ($0.tempo ?? 0).isFinite }
                .min { a, b in
                    let da = abs((a.tempo ?? 0) - average)
                    let db = abs((b.tempo ?? 0) - average)
                    return da == db ? a.date > b.date : da < db
                }?.id
        }
        return Week(
            swings: inWindow.count,
            sessions: sessions(inWindow.map(\.date), gap: gap),
            measured: tempos.count,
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

    /// The band on the chart: tempo typical of tour players, around 3:1
    static let tourBand: ClosedRange<Double> = 2.8 ... 3.2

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

    /// Days between the chart's labels: about four labels whatever the span
    static func labelStride(_ days: ClosedRange<Date>, calendar: Calendar = .current) -> Int {
        let count = calendar.dateComponents([.day], from: days.lowerBound, to: days.upperBound).day ?? 7
        return max(1, Int((Double(count) / 4).rounded(.up)))
    }

    /// The chart's tempos: the points and the tour band, with room above and below
    static func chartTempos(_ points: [TempoPoint]) -> ClosedRange<Double> {
        let values = points.map(\.ratio) + [tourBand.lowerBound, tourBand.upperBound]
        return ((values.min() ?? tourBand.lowerBound) - 0.2) ... ((values.max() ?? tourBand.upperBound) + 0.2)
    }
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
        if week.swings == 0 { return "No swings in the last 7 days." }
        var parts: [String] = []
        if week.measured < week.swings {
            parts.append("Tempo is from \(week.measured) of \(week.swings) swings: no swing was found in the rest.")
        }
        if week.spread != nil {
            parts.append("Steady means your tempo strays less than half a point from your average, which is as fine as the app can tell.")
        }
        return parts.isEmpty ? nil : parts.joined(separator: " ")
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
