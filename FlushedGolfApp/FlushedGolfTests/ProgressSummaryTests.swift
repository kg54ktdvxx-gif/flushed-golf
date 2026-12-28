// MARK: - ProgressSummaryTests.swift

// FlushedGolf - The numbers on Progress (stage 5, 18 Nov 2026): the last 7 days, sessions, the
// average tempo, how steady it was, and the swing closest to the average.

@testable import FlushedGolf
import FlushedGolfCore
import XCTest

final class ProgressSummaryTests: XCTestCase {
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Singapore")!
        return calendar
    }()

    /// Wednesday 18 Nov 2026, 18:00 Singapore time
    private lazy var now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 18, hour: 18))!

    private func swing(
        _ daysAgo: Int, hour: Int, minute: Int = 0, tempo: Double?, view: DetectedCameraView = .downTheLine, isAnalysing: Bool = false
    ) -> ProgressSummary.Swing {
        let day = calendar.date(byAdding: .day, value: -daysAgo, to: calendar.startOfDay(for: now))!
        let date = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day)!
        return ProgressSummary.Swing(id: UUID(), date: date, tempo: tempo, view: view, isAnalysing: isAnalysing)
    }

    func testTheWindowIsTodayAndTheSixDaysBefore() {
        let inside = swing(6, hour: 0, minute: 1, tempo: 3.0)
        let outside = swing(7, hour: 23, minute: 59, tempo: 3.0)
        let week = ProgressSummary.week([inside, outside], now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(week.swings, 1, "12 Nov counts, 11 Nov doesn't")
    }

    func testSessionsSplitOnGapsLongerThanHalfAnHour() {
        let times = [swing(0, hour: 9, tempo: nil), swing(0, hour: 9, minute: 20, tempo: nil),
                     swing(0, hour: 9, minute: 51, tempo: nil), swing(2, hour: 17, tempo: nil)]
        XCTAssertEqual(ProgressSummary.sessions(times.map(\.date), gap: 1800), 3)
        XCTAssertEqual(ProgressSummary.sessions([], gap: 1800), 0)
    }

    func testAverageSpreadAndTheTypicalSwing() {
        let a = swing(0, hour: 9, tempo: 2.0)
        let b = swing(0, hour: 9, minute: 5, tempo: 3.0)
        let c = swing(1, hour: 9, tempo: 4.0)
        let none = swing(1, hour: 9, minute: 5, tempo: nil)
        let week = ProgressSummary.week([a, b, c, none], now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(week.swings, 4)
        XCTAssertEqual(week.measured, 3, "a swing with no tempo counts as a swing, not in the tempo")
        XCTAssertEqual(week.averageTempo!, 3.0, accuracy: 1e-9)
        XCTAssertEqual(week.spread!, (2.0 / 3.0).squareRoot(), accuracy: 1e-9, "population standard deviation")
        XCTAssertTrue(ProgressSummary.showsSpread(week))
        XCTAssertEqual(week.typical, b.id, "3.0 is the average itself")
    }

    func testOneTempoHasNoSpreadAndTiesGoToTheNewest() {
        let only = ProgressSummary.week([swing(0, hour: 9, tempo: 3.1)], now: now, gap: 1800, calendar: calendar)
        XCTAssertNil(only.spread, "steadiness needs two swings")
        XCTAssertFalse(ProgressSummary.showsSpread(only), "one tempo: the tile is left out, not a dash")

        let older = swing(1, hour: 9, tempo: 2.5)
        let newer = swing(0, hour: 9, tempo: 3.5)
        let tie = ProgressSummary.week([older, newer], now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(tie.typical, newer.id)
    }

    /// The swing of the week is written as the average is, where one is: 3.3 is nearer an average of
    /// 3.2 than 3.0 is, but reads 3½:1 beside an average of 3:1
    func testTheSwingOfTheWeekReadsAsTheAverageDoes() {
        let reads = swing(1, hour: 9, tempo: 3.0)
        let nearer = swing(0, hour: 9, tempo: 3.3)
        let week = ProgressSummary.week([reads, nearer, swing(2, hour: 9, tempo: 3.3)], now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(week.averageTempo ?? 0, 3.2, accuracy: 1e-9)
        XCTAssertEqual(week.typical, reads.id)

        // But not one far from it: 2.76 reads 3:1 as the average of 3.22 does, and is the odd one out
        let odd = swing(1, hour: 9, tempo: 2.76)
        let rest = (0 ..< 6).map { swing(0, hour: 9, minute: $0, tempo: 3.3) }
        let far = ProgressSummary.week([odd] + rest, now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(far.typical, rest.last?.id)
    }

    func testAWeekWithoutTempo() {
        let week = ProgressSummary.week([swing(0, hour: 9, tempo: nil)], now: now, gap: 1800, calendar: calendar)
        XCTAssertNil(week.averageTempo)
        XCTAssertNil(week.typical)
        XCTAssertEqual(week.sessions, 1)
    }

    // MARK: - Tempo by practice day

    /// One point a day, the mean of that day's measured tempos; a day with none has no point
    func testTempoByDayIsTheMeanOfEachDaysMeasuredSwings() {
        let points = ProgressSummary.tempoByDay(
            [swing(0, hour: 9, tempo: 3.0), swing(0, hour: 17, tempo: 4.0), swing(0, hour: 18, tempo: nil),
             swing(2, hour: 9, tempo: 2.5), swing(4, hour: 9, tempo: nil)],
            calendar: calendar
        )
        XCTAssertEqual(points.count, 2, "the day with no swing found has no point")
        XCTAssertEqual(points.map(\.day), [2, 0].map { calendar.date(byAdding: .day, value: -$0, to: calendar.startOfDay(for: now))! }, "oldest first")
        XCTAssertEqual(points[1].ratio, 3.5, accuracy: 1e-9)
        XCTAssertEqual(points[1].count, 2, "the swing with no tempo is not in the mean")
        XCTAssertTrue(ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: nil)], calendar: calendar).isEmpty)
    }

    /// With one practice day the chart still spans the last week, in days (it showed hours, "00",
    /// until 18 Nov 2026); with older days it reaches back to the first
    func testTheChartSpansAtLeastTheLastWeek() {
        let today = calendar.startOfDay(for: now)
        func day(_ ago: Int) -> Date { calendar.date(byAdding: .day, value: -ago, to: today)! }

        let one = ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: 3.0)], calendar: calendar)
        let week = ProgressSummary.chartDays(one, now: now, calendar: calendar)
        XCTAssertEqual(week.lowerBound, day(6))
        XCTAssertEqual(week.upperBound, day(-1), "to the end of today")
        XCTAssertEqual(ProgressSummary.labelStride(week, calendar: calendar), 2, "7 days: a label every other day")

        let old = ProgressSummary.tempoByDay([swing(40, hour: 9, tempo: 3.0), swing(0, hour: 9, tempo: 3.2)], calendar: calendar)
        let long = ProgressSummary.chartDays(old, now: now, calendar: calendar)
        XCTAssertEqual(long.lowerBound, day(40))
        XCTAssertEqual(ProgressSummary.labelStride(long, calendar: calendar), 11, "about four labels whatever the span")

        let none = ProgressSummary.chartDays([], now: now, calendar: calendar)
        XCTAssertEqual(none.lowerBound, day(6))
    }

    /// The side of the chart names each whole tempo in the picture
    func testTheChartsSideNamesWholeTempos() {
        let slow = ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: 4.4)], calendar: calendar)
        XCTAssertEqual(ProgressSummary.chartTempoLabels(slow), [3, 4], "2.6 to 4.6")
        let quick = ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: 2.0)], calendar: calendar)
        XCTAssertEqual(ProgressSummary.chartTempoLabels(quick), [2, 3], "1.8 to 3.4")
        XCTAssertEqual(ProgressSummary.chartTempoLabels([]), [3], "the line alone, 2.6 to 3.4")
        let near = ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: 3.5)], calendar: calendar)
        XCTAssertEqual(ProgressSummary.chartTempoLabels(near), [3, 3.5], "2.6 to 3.7: halves, as one label is no scale")
        XCTAssertEqual(ProgressSummary.chartTempoLabels(near, halves: false), [3], "largest text: labels half a tempo apart overlap")
    }

    /// The line at 3:1 is always in the picture, with the points
    func testTheChartAlwaysShowsTheLineAtThreeToOne() {
        let slow = ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: 4.4)], calendar: calendar)
        let range = ProgressSummary.chartTempos(slow)
        XCTAssertEqual(range.lowerBound, 2.6, accuracy: 1e-9)
        XCTAssertEqual(range.upperBound, 4.6, accuracy: 1e-9)
        let quick = ProgressSummary.chartTempos(ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: 2.0)], calendar: calendar))
        XCTAssertEqual(quick.lowerBound, 1.8, accuracy: 1e-9)
        XCTAssertEqual(quick.upperBound, 3.4, accuracy: 1e-9)
    }

    // MARK: - Wording

    func testNumbersThatAreNotThereYetAreADash() {
        XCTAssertEqual(ProgressText.tempo(nil), "–")
        XCTAssertEqual(ProgressText.spread(nil), "–")
        XCTAssertEqual(ProgressText.tempo(3.26), "3½:1")
        XCTAssertEqual(ProgressText.spread(0.2), "Steady")
        XCTAssertEqual(ProgressText.spread(0.7), "Varies")
        XCTAssertEqual(ProgressText.spread(1.3), "Varies a lot")
        XCTAssertEqual(ProgressText.swings(1), "swing")
        XCTAssertEqual(ProgressText.sessions(3), "sessions")
    }

    /// The note says what the numbers rest on, and nothing when that is plain
    func testTheWeeksNote() {
        let empty = ProgressSummary.week([], now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(ProgressText.note(empty), "No swings in the last 7 days.")

        let one = ProgressSummary.week([swing(0, hour: 9, tempo: 3.0)], now: now, gap: 1800, calendar: calendar)
        XCTAssertNil(ProgressText.note(one), "one measured swing: nothing to explain")
        // A swing may have been found all the same: only the tempo is missing
        let none = ProgressSummary.week([swing(0, hour: 9, tempo: nil), swing(0, hour: 9, minute: 5, tempo: nil)], now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(ProgressText.note(none), "Tempo wasn't measured in these swings.")
        // Still being analysed is not "not measured"
        let waiting = ProgressSummary.week(
            [swing(0, hour: 9, tempo: 3.0), swing(0, hour: 9, minute: 5, tempo: nil), swing(0, hour: 9, minute: 6, tempo: nil, isAnalysing: true), swing(0, hour: 9, minute: 7, tempo: nil, isAnalysing: true)],
            now: now, gap: 1800, calendar: calendar
        )
        XCTAssertEqual(ProgressText.note(waiting), "Tempo wasn't measured in 1 of 4. 2 swings are still being analysed.")
        let justFilmed = ProgressSummary.week([swing(0, hour: 9, tempo: nil, isAnalysing: true)], now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(ProgressText.note(justFilmed), "1 swing is still being analysed.")

        let mixed = ProgressSummary.week(
            [swing(0, hour: 9, tempo: 3.0), swing(0, hour: 9, minute: 5, tempo: 3.4), swing(0, hour: 9, minute: 9, tempo: nil)],
            now: now, gap: 1800, calendar: calendar
        )
        XCTAssertEqual(
            ProgressText.note(mixed),
            "Tempo is from 2 of 3 swings; it wasn't measured in the rest. Steady means your tempo strays less than half a point from your average, which is as fine as the app can tell."
        )
    }

    /// Tempo keeps to one view (decision C4, 7 Dec 2026): face on, the same swing reads higher.
    /// The swings are still counted; their tempo is left out, and the note says so.
    func testTheWeeksTempoKeepsToOneView() {
        let swings = [
            swing(0, hour: 9, tempo: 3.0), swing(0, hour: 9, minute: 2, tempo: 3.2), swing(0, hour: 9, minute: 4, tempo: nil),
            swing(1, hour: 9, tempo: 6.8, view: .faceOn),
        ]
        let week = ProgressSummary.week(swings, now: now, gap: 1800, calendar: calendar)
        XCTAssertEqual(week.tempoView, .downTheLine)
        XCTAssertEqual(week.swings, 4)
        XCTAssertEqual(week.measured, 2)
        XCTAssertEqual(week.otherViews, 1)
        XCTAssertEqual(week.averageTempo ?? 0, 3.1, accuracy: 1e-9, "the face-on 6.8 is left out")
        XCTAssertEqual(
            ProgressText.note(week),
            "Tempo is only from the 2 swings filmed from behind; 1 filmed another way is left out. Tempo wasn't measured in 1 of 4. Steady means your tempo strays less than half a point from your average, which is as fine as the app can tell."
        )

        // A month of swings from behind, and this week only face on
        let away = (10 ..< 14).map { swing($0, hour: 9, tempo: 3.0) } + [swing(0, hour: 9, tempo: 5.0, view: .faceOn)]
        XCTAssertEqual(
            ProgressText.note(ProgressSummary.week(away, now: now, gap: 1800, calendar: calendar)),
            "No tempo this week from swings filmed from behind; 1 filmed another way is left out."
        )

        // More face on: the week keeps to face on; a tie goes to from behind
        let faceOn = swings + [swing(2, hour: 9, tempo: 5.0, view: .faceOn), swing(3, hour: 9, tempo: 5.5, view: .faceOn)]
        XCTAssertEqual(ProgressSummary.tempoView(faceOn, now: now), .faceOn)
        XCTAssertEqual(ProgressSummary.tempoView(swings + [swing(2, hour: 9, tempo: 5.0, view: .faceOn)], now: now), .downTheLine)
        // No swing with a view set: those with none are compared with each other
        XCTAssertEqual(ProgressSummary.tempoView([swing(0, hour: 9, tempo: 3.0, view: .unknown)], now: now), .unknown)
        // Only swings of the last 30 days decide, while there are any
        XCTAssertEqual(
            ProgressSummary.tempoView([swing(0, hour: 9, tempo: 3.0)] + (40 ..< 43).map { swing($0, hour: 9, tempo: 5.0, view: .faceOn) }, now: now),
            .downTheLine
        )
    }

    /// The band is the golfer's own usual for the view (decision C6, 7 Dec 2026): the middle half
    /// of the last 30 days' tempos, from five swings
    func testTheOwnBandIsTheMiddleHalfOfTheLast30Days() throws {
        let tempos = [2.6, 2.8, 3.0, 3.2, 3.4, 3.6, 4.0, 4.4, 5.0]
        let swings = tempos.enumerated().map { swing($0.offset, hour: 9, tempo: $0.element) }
            + [swing(1, hour: 10, tempo: 7.0, view: .faceOn), swing(31, hour: 9, tempo: 9.0)]
        let band = try XCTUnwrap(ProgressSummary.ownBand(swings, view: .downTheLine, now: now))
        XCTAssertEqual(band.lowerBound, 3.0, accuracy: 1e-9, "the face-on 7.0 and the 9.0 of 31 days ago are left out")
        XCTAssertEqual(band.upperBound, 4.0, accuracy: 1e-9)
        XCTAssertNil(ProgressSummary.ownBand(Array(swings.prefix(4)), view: .downTheLine, now: now), "four swings say nothing of a usual")
        XCTAssertNil(ProgressSummary.ownBand(swings, view: .faceOn, now: now))
        // The chart's scale takes in the band it shades
        let points = ProgressSummary.tempoByDay([swing(0, hour: 9, tempo: 3.5)], calendar: calendar)
        XCTAssertEqual(ProgressSummary.chartTempos(points, band: 2.0 ... 5.0), 1.8 ... 5.2)
    }

    func testTheLatestTempoNamesItsDay() {
        let today = ProgressSummary.TempoPoint(day: calendar.startOfDay(for: now), ratio: 3.42, count: 3)
        XCTAssertEqual(ProgressText.day(today.day, now: now, calendar: calendar), "today")
        XCTAssertEqual(ProgressText.latestSpoken(today, now: now, calendar: calendar), "Latest tempo about 3 and a half to 1, today, from 3 swings")

        let earlier = ProgressSummary.TempoPoint(day: calendar.date(byAdding: .day, value: -3, to: today.day)!, ratio: 3.0, count: 1)
        XCTAssertNotEqual(ProgressText.day(earlier.day, now: now, calendar: calendar), "today")
        XCTAssertTrue(ProgressText.latestSpoken(earlier, now: now, calendar: calendar).hasSuffix(", from 1 swing"))
    }

    func testTheSwingOfTheWeekIsNamedByItsNumberAndDay() {
        XCTAssertEqual(ProgressText.typical(number: 4, recordedAt: Date()), "Swing 4 · Today")
    }
}
